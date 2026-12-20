// «Modelli consigliati» (spec 2026-11-23-image-engine-deck, §12 and §16):
// the catalog, ComfyUI's templates, Hugging Face, unsloth and Hugging Bay
// merged into rows rated on this machine. Hugging Face and Hugging Bay are
// fakes that count their calls, the clock is fixed, the cache lives in a
// temp folder of the test, the machine and its disk come from the image
// fakes. No network, no ComfyUI, no ~/.brainiac.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/image_engine/io/image_engine_cache.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../core/model_catalog/machine_fixtures.dart';
import 'images_fakes.dart';
import 'settings_screen_fakes.dart' show SeededSettings;

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// A real reply, trimmed, from `test/fixtures/image_engine/`.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

/// A repository as Hugging Face describes one, read as the client reads it.
HfRepoSummary _summary(
  String id, {
  int downloads = 0,
  int likes = 0,
  List<String> bases = const [],
  List<String> tags = const [],
}) => HfHubClient.parseRepo(
  jsonEncode({
    'id': id,
    'downloads': downloads,
    'likes': likes,
    'gated': false,
    'private': false,
    'tags': [
      ...tags,
      'license:apache-2.0',
      for (final base in bases) 'base_model:$base',
    ],
  }),
)!;

/// [r] with [tag] among its tags, as Hugging Face would list it.
HfRepoSummary _tagged(HfRepoSummary r, String tag) => HfRepoSummary(
  id: r.id,
  downloads: r.downloads,
  likes: r.likes,
  trendingScore: r.trendingScore,
  license: r.license,
  baseModels: r.baseModels,
  pipelineTag: r.pipelineTag,
  lastModified: r.lastModified,
  tags: {...r.tags, tag},
);

/// unsloth/Qwen-Image-2512-GGUF's four quantizations, read on 2026-11-24.
const _qwenTree = [
  HfFileInfo(path: 'README.md', bytes: 15686),
  HfFileInfo(path: 'qwen-image-2512-Q4_K_M.gguf', bytes: 13299575328),
  HfFileInfo(path: 'qwen-image-2512-Q5_K_M.gguf', bytes: 15395441184),
  HfFileInfo(path: 'qwen-image-2512-Q6_K.gguf', bytes: 17948936736),
  HfFileInfo(path: 'qwen-image-2512-Q8_0.gguf', bytes: 22354590240),
];

/// Hugging Face, faked: each call answers from the maps and is kept in
/// [calls]; nothing reaches the network.
class _Hub extends HfHubClient {
  _Hub()
    : super(
        get: (_, _) async => throw StateError('nessuna rete nei test'),
        post: (_, _, _) async => throw StateError('nessuna rete nei test'),
      );

  /// By «author/tag»; a pair not named lists nothing.
  final lists = <String, List<HfRepoSummary>>{};

  /// By the id asked; one not named answers as a plain public repository.
  final repos = <String, HfRepoSummary>{};

  /// By repository; one not named holds no file.
  final trees = <String, List<HfFileInfo>>{};

  /// The size of a file by «repo/path»; [anySize] for the others (null:
  /// Hugging Face does not know them).
  final sizes = <String, int>{};
  int? anySize;

  /// The calls that get no answer: those starting with one of these.
  final failing = <String>{};

  /// A call waits for this, when set: a Hugging Face that answers late.
  Completer<void>? hold;

  final calls = <String>[];

  Future<bool> _asked(String call) async {
    calls.add(call);
    final wait = hold;
    if (wait != null) await wait.future;
    return !failing.any(call.startsWith);
  }

  @override
  Future<List<HfRepoSummary>?> list({
    String? author,
    String? pipelineTag,
    String? search,
    String sort = 'downloads',
    int limit = 50,
  }) async {
    if (!await _asked('list $author $pipelineTag')) return null;
    return lists['$author/$pipelineTag'] ?? const [];
  }

  @override
  Future<HfRepoSummary?> repo(String id) async {
    if (!await _asked('repo $id')) return null;
    return repos[id] ?? _summary(id);
  }

  @override
  Future<List<HfFileInfo>?> tree(
    String id,
    String revision, {
    String? folder,
  }) async {
    if (!await _asked('tree $id $revision')) return null;
    return trees[id] ?? const [];
  }

  @override
  Future<Map<String, HfFileInfo>?> pathsInfo(
    String id,
    String revision,
    List<String> paths,
  ) async {
    if (!await _asked('paths $id $revision ${paths.join(',')}')) return null;
    return {
      for (final path in paths)
        if ((sizes['$id/$path'] ?? anySize) case final bytes?)
          path: HfFileInfo(path: path, bytes: bytes, sha256: 'a' * 64),
    };
  }
}

/// ComfyUI's templates of the index fixture, with the two workflows the
/// fixtures hold read in (Z-Image Turbo, Wan 2.2 5B), the files of [read]
/// for others of the index, and [extra].
TemplatesSnapshot _templates({
  List<ComfyTemplate> extra = const [],
  Map<String, List<TemplateFile>> read = const {},
}) {
  final index = parseTemplatesIndex(_fixture('templates_index_min.json'));
  final workflows = {
    'image_z_image_turbo': parseTemplateWorkflow(
      _fixture('template_z_image_turbo.json'),
    )!,
    'video_wan2_2_5B_ti2v': parseTemplateWorkflow(
      _fixture('template_wan22_5b.json'),
    )!,
    for (final MapEntry(:key, :value) in read.entries)
      key: (files: value, nodeTypes: const <String>{'UNETLoader'}),
  };
  return TemplatesSnapshot(
    version: '0.11.114',
    readAt: DateTime(2026, 11, 24, 9),
    fromCache: false,
    templates: [
      for (final t in index.templates)
        switch (workflows[t.name]) {
          final w? => t.copyWithWorkflow(
            files: w.files,
            nodeTypes: w.nodeTypes,
          ),
          null => t,
        },
      ...extra,
    ],
    skipped: index.skipped,
  );
}

/// A workflow read in, with [files] as (folder, name, url).
ComfyTemplate _workflow(
  String name, {
  required List<(String, String, String)> files,
  String model = 'Test',
  int usage = 0,
}) =>
    ComfyTemplate(
      name: name,
      title: name,
      category: 'Image',
      tags: const ['Image', 'Text to Image'],
      models: [model],
      usage: usage,
    ).copyWithWorkflow(
      files: [
        for (final (folder, file, url) in files)
          TemplateFile(name: file, directory: folder, url: url),
      ],
      nodeTypes: const {'UNETLoader', 'CLIPLoader', 'VAELoader'},
    );

/// A video workflow no recipe has, hand-made: Wan 2.2 5B with city96's
/// GGUF text encoder in place of the fp8 one, every file on this machine's
/// disk. Hugging Face sizes it: the catalog sizes only the files of its
/// recipe Wan 2.2 TI2V 5B, which ComfyUI's own Wan 2.2 5B is one row with.
ComfyTemplate _wanGgufEncoder() {
  const wan22 =
      'https://huggingface.co/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/'
      'resolve/main/split_files';
  return const ComfyTemplate(
    name: 'video_hand_made_wan22_5b_gguf_encoder',
    title: 'Wan 2.2 5B, GGUF encoder',
    category: 'Video',
    tags: ['Text to Video', 'Video'],
    models: ['Wan2.2 GGUF encoder'],
    usage: 386,
  ).copyWithWorkflow(
    files: [
      TemplateFile(
        name: 'wan2.2_ti2v_5B_fp16.safetensors',
        directory: 'diffusion_models',
        url: '$wan22/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors',
      ),
      TemplateFile(
        name: 'umt5-xxl-encoder-Q5_K_M.gguf',
        directory: 'text_encoders',
        url:
            'https://huggingface.co/city96/umt5-xxl-encoder-gguf/resolve/'
            'main/umt5-xxl-encoder-Q5_K_M.gguf',
      ),
      TemplateFile(
        name: 'wan2.2_vae.safetensors',
        directory: 'vae',
        url: '$wan22/vae/wan2.2_vae.safetensors',
      ),
    ],
    nodeTypes: const {'UNETLoader', 'CLIPLoaderGGUF', 'VAELoader'},
  );
}

const _handMadeWan = 'comfy:video_hand_made_wan22_5b_gguf_encoder';

/// The R9700 with [room] bytes free for a new model: nobody holds it.
GpuNow _room(int room) => GpuNow(
  totalBytes: r9700.gpu!.vramBytes,
  usedBytes: r9700.gpu!.vramBytes - room - gib,
);

/// Hugging Face, Hugging Bay, the clock and the cache of one test: what
/// they said on 2026-11-24, and what the test changes.
class _World {
  _World() : tmp = Directory.systemTemp.createTempSync('suggestions_test_') {
    addTearDown(() => tmp.deleteSync(recursive: true));
    hub.lists['Comfy-Org/text-to-image'] = HfHubClient.parseList(
      _fixture('hf_list_comfy_org.json'),
    )!;
    hub.lists['unsloth/text-to-image'] = HfHubClient.parseList(
      _fixture('hf_list_unsloth_t2i.json'),
    )!;
    hub.repos['Comfy-Org/Z-Image-Turbo'] = HfHubClient.parseRepo(
      _fixture('hf_repo_z_image_turbo.json'),
    )!;
    // ComfyUI's repackaged Wan 2.2 was renamed: Hugging Face answers under
    // the new name, which the catalog's Wan 2.2 TI2V 5B asks by.
    final wan22 = hub.lists['Comfy-Org/text-to-image']!.singleWhere(
      (r) => r.id == 'Comfy-Org/Wan-2.2',
    );
    hub.repos['Comfy-Org/Wan_2.2_ComfyUI_Repackaged'] = wan22;
    hub.repos['Comfy-Org/Wan-2.2'] = wan22;
    // The test's say-so: Hugging Face naming Qwen-Image 2512 as the base of
    // ComfyUI's Qwen-Image (on 2026-11-24 it named DiffSynth-Studio's).
    hub.repos['Comfy-Org/Qwen-Image'] = _summary(
      'Comfy-Org/Qwen-Image',
      downloads: 2801357,
      likes: 551,
      bases: const ['Qwen/Qwen-Image-2512'],
    );
    hub.trees['unsloth/Z-Image-Turbo-GGUF'] = HfHubClient.parseTree(
      _fixture('hf_tree_unsloth_z_image_gguf.json'),
    )!;
    hub.trees['unsloth/Qwen-Image-2512-GGUF'] = _qwenTree;
    // Wan 2.2 5B's files, as this machine has them.
    hub.sizes.addAll({
      'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/diffusion_models/'
              'wan2.2_ti2v_5B_fp16.safetensors':
          9999658848,
      'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/vae/'
              'wan2.2_vae.safetensors':
          1409400960,
      'Comfy-Org/Wan_2.1_ComfyUI_repackaged/split_files/text_encoders/'
              'umt5_xxl_fp8_e4m3fn_scaled.safetensors':
          6735906897,
      // city96's GGUF encoder of [_wanGgufEncoder], read on 2026-11-24.
      'city96/umt5-xxl-encoder-gguf/umt5-xxl-encoder-Q5_K_M.gguf': 4145878880,
    });
  }

  final Directory tmp;
  final hub = _Hub();

  /// Hugging Bay's text-to-image search of the fixture, with 340 stars on
  /// Tongyi-MAI/Z-Image-Turbo; the other tasks find nothing.
  final bay = FakeHuggingBayClient(
    answer: (task) => task != 'text-to-image'
        ? const []
        : [
            for (final a in HuggingBayClient.parseSearch(
              _fixture('hb_search_t2i.json'),
            ))
              a.repo == 'Tongyi-MAI/Z-Image-Turbo'
                  ? HbArtifact(
                      repo: a.repo,
                      task: a.task,
                      license: a.license,
                      downloads: a.downloads,
                      stars: 340,
                    )
                  : a,
          ],
  );

  DateTime today = DateTime.utc(2026, 11, 24, 10, 32);
  TemplatesSnapshot? templates = _templates();

  /// How many times ComfyUI's templates were read.
  var templateReads = 0;

  File get cacheFile =>
      File(p.join(tmp.path, 'image_engine', suggestionsCacheFile));

  /// Every call so far, Hugging Face's and Hugging Bay's, sorted.
  List<String> get calls =>
      [...hub.calls, for (final task in bay.tasks) 'search $task']..sort();

  void forget() {
    hub.calls.clear();
    bay.tasks.clear();
  }

  /// The app as the suggestions see it: GPU [now] on the R9700, the models
  /// folder [index] (empty by default), this test's sources and cache.
  ProviderContainer container({
    GpuNow? now = nowFree,
    ModelFolderIndex index = const ModelFolderIndex(rootExists: true),
  }) {
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => SeededSettings(_comfyui),
        ),
        ...imagesFakes(now: now, folderIndex: index),
        ...imageFakes(
          hub: hub,
          bay: bay,
          cache: ImageEngineCache(root: p.join(tmp.path, 'image_engine')),
        ),
        comfyTemplatesProvider.overrideWith((ref) async {
          templateReads++;
          return templates;
        }),
        comfyNodeFactsProvider.overrideWith((ref) async => null),
        suggestionsClockProvider.overrideWithValue(() => today),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// The snapshot of [c], once the disk and its recipes are read, watched
  /// as a page watches it.
  Future<SuggestionsSnapshot> read(ProviderContainer c) async {
    c.listen(recipeStatesProvider, (_, _) {});
    await c.read(modelFolderIndexProvider.future);
    c.listen(imageSuggestionsProvider, (_, _) {});
    return c.read(imageSuggestionsProvider.future);
  }
}

/// Waits, up to 2 s, until [done] holds.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'still not so after 2 s');
}

List<String> _ids(SuggestionsSnapshot s) => [
  for (final (r, _) in s.ranked) r.id,
];

ImageSuggestion? _row(SuggestionsSnapshot s, String id) {
  for (final (r, _) in s.ranked) {
    if (r.id == id) return r;
  }
  return null;
}

FitVerdict _verdict(SuggestionsSnapshot s, String id) =>
    s.ranked.singleWhere((r) => r.$1.id == id).$2;

SourceStatus _source(SuggestionsSnapshot s, SuggestionSource source) =>
    s.sources.singleWhere((x) => x.source == source);

/// Every repository summary in a JSON tree: a map with an id and tags.
Iterable<Map<String, Object?>> _summariesIn(Object? node) sync* {
  if (node is Map<String, Object?>) {
    if (node['id'] is String && node['tags'] is List) yield node;
    for (final v in node.values) {
      yield* _summariesIn(v);
    }
  } else if (node is List) {
    for (final v in node) {
      yield* _summariesIn(v);
    }
  }
}

void main() {
  group('the requests', () {
    test('one refresh asks at most 40 times; the most used workflows get '
        'the budget first', () async {
      final w = _World();
      // Thirty workflows, each from two repositories of its own and with a
      // GGUF version of unsloth: far more than 40 requests would want.
      w.templates = TemplatesSnapshot(
        version: '0.11.114',
        readAt: DateTime(2026, 11, 24, 9),
        fromCache: false,
        skipped: 0,
        templates: [
          for (var i = 0; i < 30; i++)
            _workflow(
              't$i',
              model: 'Family $i',
              usage: 1000 - i,
              files: [
                (
                  'diffusion_models',
                  'model${i}_bf16.safetensors',
                  'https://huggingface.co/Org$i/Model$i/resolve/main/'
                      'model${i}_bf16.safetensors',
                ),
                (
                  'text_encoders',
                  'te$i.safetensors',
                  'https://huggingface.co/Enc$i/Te$i/resolve/main/'
                      'te$i.safetensors',
                ),
              ],
            ),
        ],
      );
      w.hub.lists['unsloth/text-to-image'] = [
        for (var i = 0; i < 30; i++)
          _summary('unsloth/Model$i-GGUF', likes: 50, bases: ['Org$i/Model$i']),
      ];
      w.hub.anySize = 2 * gib;

      final snap = await w.read(w.container());

      expect(w.calls.length, lessThanOrEqualTo(suggestionsRequestBudget));
      expect(
        w.calls,
        hasLength(suggestionsRequestBudget),
        reason: 'more is wanted than the budget: it is spent whole',
      );
      expect(w.hub.calls.where((c) => c.startsWith('list ')), hasLength(8));
      expect(w.bay.tasks, hasLength(hbTasks.length));
      expect(w.hub.calls.where((c) => c.startsWith('tree ')), isNotEmpty);
      expect(w.hub.calls, contains('repo Org0/Model0'));
      expect(w.hub.calls, isNot(contains('repo Org29/Model29')));
      expect(_ids(snap), contains('comfy:t0'));
      expect(_ids(snap), isNot(contains('comfy:t29')));
    });

    test('Hugging Face lists the two authors for the four tasks, and '
        'Hugging Bay is asked search(task:) for each of hbTasks', () async {
      final w = _World();
      await w.read(w.container());
      expect(w.calls.where((c) => c.startsWith('list ')), [
        for (final author in ['Comfy-Org', 'unsloth'])
          for (final tag in [
            'image-to-image',
            'image-to-video',
            'text-to-image',
            'text-to-video',
          ])
            'list $author $tag',
      ]);
      expect([...w.bay.tasks]..sort(), [...hbTasks]..sort());
    });

    test('within 24 h a second read asks nothing; after 25 h it asks '
        'again', () async {
      final w = _World();
      final first = await w.read(w.container());
      final asked = w.calls;
      expect(asked, isNotEmpty);

      w.forget();
      w.today = w.today.add(const Duration(hours: 23));
      final second = await w.read(w.container());
      expect(w.calls, isEmpty);
      expect(_ids(second), _ids(first));
      final hf = _source(second, SuggestionSource.huggingFace);
      expect(hf.fromCache, isTrue);
      expect(hf.failed, isFalse);

      w.forget();
      w.today = w.today.add(const Duration(hours: 2));
      await w.read(w.container());
      expect(w.calls, asked);
    });

    test('a bump of imageSuggestionsRefresh asks everything again at once, '
        'and only once', () async {
      final w = _World();
      final c = w.container();
      final sub = c.listen(imageSuggestionsProvider, (_, _) {});
      await w.read(c);
      final asked = w.calls;

      w.forget();
      c.read(imageSuggestionsRefresh.notifier).state++;
      await c.read(imageSuggestionsProvider.future);
      expect(w.calls, asked);

      // Built anew with the same bump: it was served, nothing is asked twice.
      w.forget();
      final reads = w.templateReads;
      c.invalidate(comfyTemplatesProvider);
      await c.read(imageSuggestionsProvider.future);
      expect(w.templateReads, reads + 1);
      expect(w.calls, isEmpty);
      sub.close();
    });

    test('the requests are the same with an empty models folder and a full '
        'one: what is on the disk never leaves the machine', () async {
      final empty = _World();
      final none = await empty.read(empty.container());
      final full = _World();
      final all = await full.read(full.container(index: thisMachineIndex));

      expect(full.calls, empty.calls);
      // Only the rows differ: Wan 2.2 5B is on this machine's disk, ready.
      expect(_ids(none), contains('recipe:wan22-ti2v-5b'));
      expect(_ids(all), isNot(contains('recipe:wan22-ti2v-5b')));
    });

    test('a page closed while Hugging Face is asked starts nothing new; the '
        'next asks the rest, never again what came', () async {
      final w = _World();
      final hold = w.hub.hold = Completer<void>();
      final c = w.container();
      c.listen(recipeStatesProvider, (_, _) {});
      await c.read(modelFolderIndexProvider.future);
      final page = c.listen(imageSuggestionsProvider, (_, _) {});
      await _until(() => w.hub.calls.length == 4);
      page.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      w.hub.hold = null;
      hold.complete();
      await _until(w.cacheFile.existsSync);
      expect(w.hub.calls, hasLength(4));
      expect(w.bay.tasks, isEmpty);

      final snap = await w.read(c);
      expect(w.calls.toSet(), hasLength(w.calls.length));
      expect(w.calls.where((call) => call.startsWith('list ')), hasLength(8));
      expect(_ids(snap), contains('recipe:wan22-ti2v-5b'));
    });

    test('two builds at once never ask the same thing twice', () async {
      final w = _World();
      final hold = w.hub.hold = Completer<void>();
      final c = w.container();
      c.listen(imageSuggestionsProvider, (_, _) {});
      c.listen(recipeStatesProvider, (_, _) {});
      await c.read(modelFolderIndexProvider.future);
      final reading = c.read(imageSuggestionsProvider.future);
      await _until(() => w.hub.calls.isNotEmpty);
      // ComfyUI's templates read again while Hugging Face is still asked:
      // the suggestions are built anew.
      c.invalidate(comfyTemplatesProvider);
      await _until(() => w.templateReads == 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      w.hub.hold = null;
      hold.complete();
      await reading;
      final snap = await c.read(imageSuggestionsProvider.future);
      expect(w.calls.toSet(), hasLength(w.calls.length));
      expect(_ids(snap), contains('recipe:wan22-ti2v-5b'));
    });
  });

  group('the sources', () {
    test('one status per source, in their order', () async {
      final w = _World();
      final snap = await w.read(w.container());
      expect([for (final s in snap.sources) s.source], SuggestionSource.values);
      final catalog = _source(snap, SuggestionSource.catalog);
      expect(catalog.readAt, DateTime.parse(imageCatalogCheckedOn));
      final comfy = _source(snap, SuggestionSource.comfy);
      expect(comfy.readAt, w.templates!.readAt);
      expect(comfy.fromCache, isFalse);
      for (final source in [
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
        SuggestionSource.huggingBay,
      ]) {
        final status = _source(snap, source);
        expect(status.failed, isFalse, reason: source.label);
        expect(status.fromCache, isFalse, reason: source.label);
        expect(status.readAt!.isAtSameMomentAs(w.today), isTrue);
      }
    });

    test('ComfyUI silent and nothing cached: the catalog\'s recipes still '
        'come, and ComfyUI\'s status says so', () async {
      final w = _World();
      w.templates = null;
      final snap = await w.read(w.container());
      final comfy = _source(snap, SuggestionSource.comfy);
      expect(comfy.failed, isTrue);
      expect(comfy.readAt, isNull);
      expect(_ids(snap), contains('recipe:sd15'));
      expect(_ids(snap).where((id) => id.startsWith('comfy:')), isEmpty);
      final sd15 = _row(snap, 'recipe:sd15')!;
      expect(sd15.template, isNull);
      expect(sd15.sources, isNot(contains(SuggestionSource.comfy)));
    });

    test('Hugging Bay silent: its stars of yesterday stay, and its status '
        'says so; the other sources are today\'s', () async {
      final w = _World();
      final yesterday = w.today;
      await w.read(w.container());

      w.today = yesterday.add(const Duration(hours: 25));
      w.bay.answer = (_) => null;
      final snap = await w.read(w.container());

      final bay = _source(snap, SuggestionSource.huggingBay);
      expect(bay.failed, isTrue);
      expect(bay.fromCache, isTrue);
      expect(bay.readAt!.isAtSameMomentAs(yesterday), isTrue);
      for (final source in [
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
      ]) {
        final status = _source(snap, source);
        expect(status.failed, isFalse, reason: source.label);
        expect(status.fromCache, isFalse, reason: source.label);
        expect(status.readAt!.isAtSameMomentAs(w.today), isTrue);
      }
      // Z-Image Turbo's 340 stars, through its base Tongyi-MAI/Z-Image-Turbo.
      final z = _row(snap, 'recipe:z-image-turbo')!;
      expect(z.hb?.stars, 340);
      expect(z.sources, contains(SuggestionSource.huggingBay));
      expect(_ids(snap), contains('recipe:wan22-ti2v-5b'));
    });

    test('Hugging Face half silent: yesterday\'s sizes keep the workflow, '
        'and its status reads the oldest of what it shows', () async {
      final w = _World();
      w.templates = _templates(extra: [_wanGgufEncoder()]);
      final yesterday = w.today;
      await w.read(w.container());

      // The lists and the repositories answer today; the sizes and the
      // trees do not.
      w.today = yesterday.add(const Duration(hours: 25));
      w.hub.failing.addAll(['paths ', 'tree ']);
      final snap = await w.read(w.container());

      final wan = _row(snap, _handMadeWan)!;
      expect(wan.downloadBytes, 9999658848 + 4145878880 + 1409400960);
      for (final source in [
        SuggestionSource.huggingFace,
        SuggestionSource.unsloth,
      ]) {
        final status = _source(snap, source);
        expect(status.failed, isTrue, reason: source.label);
        expect(status.fromCache, isTrue, reason: source.label);
        expect(status.readAt!.isAtSameMomentAs(yesterday), isTrue);
      }
      expect(_source(snap, SuggestionSource.huggingBay).failed, isFalse);
    });
  });

  group('the rows', () {
    test('a recipe and a workflow with the same files are one row: the '
        'catalog sizes them, no paths-info is spent', () async {
      final w = _World();
      // No GGUF version to share the family with.
      w.hub.trees.remove('unsloth/Z-Image-Turbo-GGUF');
      final snap = await w.read(w.container());

      final z = _row(snap, 'recipe:z-image-turbo')!;
      expect(z.template?.name, 'image_z_image_turbo');
      expect(
        z.sources,
        containsAll([
          SuggestionSource.catalog,
          SuggestionSource.comfy,
          SuggestionSource.huggingFace,
        ]),
      );
      expect(
        {for (final f in z.template!.files) f.name: f.bytes},
        {
          'qwen_3_4b.safetensors': 8044982048,
          'ae.safetensors': 335304388,
          'z_image_turbo_bf16.safetensors': 12309866400,
        },
      );
      expect(_ids(snap), isNot(contains('comfy:image_z_image_turbo')));
      expect(
        w.calls.where((call) => call.contains('Comfy-Org/z_image_turbo')),
        isEmpty,
      );
      expect(w.calls, contains('repo Comfy-Org/Z-Image-Turbo'));
    });

    test('one per family within each function: Z-Image Turbo makes images '
        'and, in another workflow, enlarges them', () async {
      final w = _World();
      const zit = 'https://huggingface.co/Comfy-Org/z_image_turbo/resolve/main';
      w.templates = _templates(
        read: {
          'utility_z_image_turbo_2k_upscaler.app': [
            TemplateFile(
              name: 'z_image_turbo_bf16.safetensors',
              directory: 'diffusion_models',
              url:
                  '$zit/split_files/diffusion_models/'
                  'z_image_turbo_bf16.safetensors',
            ),
            TemplateFile(
              name: 'qwen_3_4b.safetensors',
              directory: 'text_encoders',
              url: '$zit/split_files/text_encoders/qwen_3_4b.safetensors',
            ),
            TemplateFile(
              name: 'ae.safetensors',
              directory: 'vae',
              url: '$zit/split_files/vae/ae.safetensors',
            ),
            TemplateFile(
              name: 'RealESRGAN_x4plus.safetensors',
              directory: 'upscale_models',
              url:
                  'https://huggingface.co/Comfy-Org/Real-ESRGAN_repackaged/'
                  'resolve/main/RealESRGAN_x4plus.safetensors',
            ),
          ],
        },
      );
      // Renamed: Hugging Face answers as Comfy-Org/Z-Image-Turbo.
      w.hub.repos['Comfy-Org/z_image_turbo'] =
          w.hub.repos['Comfy-Org/Z-Image-Turbo']!;
      w.hub.sizes.addAll({
        'Comfy-Org/z_image_turbo/split_files/diffusion_models/'
                'z_image_turbo_bf16.safetensors':
            12309866400,
        'Comfy-Org/z_image_turbo/split_files/text_encoders/'
                'qwen_3_4b.safetensors':
            8044982048,
        'Comfy-Org/z_image_turbo/split_files/vae/ae.safetensors': 335304388,
        'Comfy-Org/Real-ESRGAN_repackaged/RealESRGAN_x4plus.safetensors':
            66857836,
      });
      final snap = await w.read(w.container());

      final upscale = _row(
        snap,
        'comfy:utility_z_image_turbo_2k_upscaler.app',
      )!;
      expect(upscale.function, ImageFunction.upscaleImage);
      expect(upscale.familyKey, _row(snap, 'recipe:z-image-turbo')!.familyKey);
      expect(
        upscale.downloadBytes,
        12309866400 + 8044982048 + 335304388 + 66857836,
      );
    });

    test('Qwen-Image 2512 with 21 GB free comes with unsloth\'s Q6_K: Q8_0 '
        'and the fp8 pipeline fit only at rest', () async {
      final w = _World();
      final snap = await w.read(w.container(now: _room(21 * gib)));

      final row = _row(snap, 'gguf:recipe:qwen-image-2512')!;
      expect(row.kind, SuggestionKind.variant);
      expect(row.variant!.repo, 'unsloth/Qwen-Image-2512-GGUF');
      expect(row.variant!.quant, 'Q6_K');
      expect(row.variant!.baseModel, 'Qwen/Qwen-Image-2512');
      expect(
        [for (final o in row.otherQuants) o.quant],
        ['Q8_0', 'Q5_K_M', 'Q4_K_M'],
      );
      expect(_verdict(snap, row.id).fit, Fit.fitsNow);
      // The quant, the VAE and the LoRA (more than the 8,7 GB encoder),
      // plus 1,5 GB.
      expect(
        row.peakVramBytes,
        17948936736 + 253806246 + 1698951104 + gib * 3 ~/ 2,
      );
      // The quant instead of the fp8 model, with the pipeline's other files.
      expect(
        row.downloadBytes,
        17948936736 + 9384670680 + 253806246 + 1698951104,
      );
      expect(row.recipe?.id, 'qwen-image-2512');
      expect(
        row.sources,
        containsAll([
          SuggestionSource.catalog,
          SuggestionSource.huggingFace,
          SuggestionSource.unsloth,
        ]),
      );
      // The fp8 pipeline needs 22 GB: its family shows the variant.
      expect(_row(snap, 'recipe:qwen-image-2512'), isNull);
    });

    test('a gated base on Hugging Bay brings its stars, never its gate: a '
        'public repackage and its GGUF version stay offered', () async {
      final w = _World();
      w.bay.answer = (task) => task != 'text-to-image'
          ? const []
          : const [
              HbArtifact(
                repo: 'Tongyi-MAI/Z-Image-Turbo',
                task: 'text-to-image',
                license: 'apache-2.0',
                downloads: 887412,
                stars: 340,
                gated: true,
              ),
            ];
      final free = await w.read(w.container());
      final z = _row(free, 'recipe:z-image-turbo')!;
      expect(_verdict(free, z.id).fit, Fit.fitsNow);
      expect(z.hb?.stars, 340);
      expect(z.hb?.gated, isFalse);
      expect(entryOf(z).licence.gated, isFalse);

      // The GGUF version, through unsloth's base, the same.
      final nine = await w.read(w.container(now: _room(9 * gib)));
      final v = _row(nine, 'gguf:recipe:z-image-turbo')!;
      expect(_verdict(nine, v.id).fit, Fit.fitsNow);
      expect(v.hb?.stars, 340);
      expect(v.hb?.gated, isFalse);
    });

    test('a gated row of the repository itself on Hugging Bay still gates '
        'it', () async {
      final w = _World();
      // No GGUF version to take the family.
      w.hub.trees.remove('unsloth/Z-Image-Turbo-GGUF');
      w.bay.answer = (task) => task != 'text-to-image'
          ? const []
          : const [
              HbArtifact(
                repo: 'Comfy-Org/Z-Image-Turbo',
                task: 'text-to-image',
                downloads: 1,
                stars: 3,
                gated: true,
              ),
            ];
      final snap = await w.read(w.container());
      final z = _verdict(snap, 'recipe:z-image-turbo');
      expect(z.fit, Fit.notFor);
      expect(z.label, HfHubClient.gatedReason);
    });

    test('Hugging Bay gating the pipeline\'s own repository gates its GGUF '
        'version too when its files live there', () async {
      final w = _World();
      w.bay.answer = (task) => task != 'text-to-image'
          ? const []
          : const [
              HbArtifact(
                repo: 'Comfy-Org/Z-Image-Turbo',
                task: 'text-to-image',
                downloads: 1,
                stars: 3,
                gated: true,
              ),
            ];
      final snap = await w.read(w.container());
      final family = [
        for (final r in snap.ranked)
          if (r.$1.familyKey == 'zimageturbo') r,
      ];
      expect(family, hasLength(1));
      for (final (row, verdict) in family) {
        expect(verdict.fit, Fit.notFor, reason: row.id);
        expect(verdict.label, HfHubClient.gatedReason, reason: row.id);
      }
    });

    test('the pipeline\'s row on Hugging Bay passes its stars to the GGUF '
        'version, never its gate', () async {
      final w = _World();
      w.templates = _templates(
        extra: [
          _workflow(
            'bay_turbo',
            model: 'Bay Turbo',
            usage: 50,
            files: const [
              (
                'diffusion_models',
                'z_image_turbo_bf16.safetensors',
                'https://huggingface.co/Org/A/resolve/main/'
                    'z_image_turbo_bf16.safetensors',
              ),
              (
                'vae',
                'ae.safetensors',
                'https://huggingface.co/Org/B/resolve/main/ae.safetensors',
              ),
            ],
          ),
        ],
      );
      w.hub.repos['Org/A'] = _summary(
        'Org/A',
        bases: const ['Tongyi-MAI/Z-Image-Turbo'],
      );
      w.hub.sizes.addAll({
        'Org/A/z_image_turbo_bf16.safetensors': 12309866400,
        'Org/B/ae.safetensors': 335304388,
      });
      // Hugging Bay knows Org/A only, gated: neither unsloth's repository
      // nor its base.
      w.bay.answer = (task) => task != 'text-to-image'
          ? const []
          : const [
              HbArtifact(
                repo: 'Org/A',
                task: 'text-to-image',
                downloads: 1,
                stars: 7,
                gated: true,
              ),
            ];
      final snap = await w.read(w.container());

      // The pipeline is gated by its own row; the GGUF version, whose VAE
      // comes from Org/B, is not: it takes the family.
      expect(_row(snap, 'comfy:bay_turbo'), isNull);
      final v = _row(snap, 'gguf:comfy:bay_turbo')!;
      expect(_verdict(snap, v.id).fit, Fit.fitsNow);
      expect(v.hb?.stars, 7);
      expect(v.hb?.gated, isFalse);
    });

    test('a GGUF version whose other files live in a gated repository is '
        'gated too: no row of the family fits (ruling R33)', () async {
      final w = _World();
      // ComfyUI's Z-Image Turbo, encoder and VAE included, behind an account.
      w.hub.repos['Comfy-Org/Z-Image-Turbo'] = HfHubClient.parseRepo(
        _fixture(
          'hf_repo_z_image_turbo.json',
        ).replaceFirst('"gated": false', '"gated": "manual"'),
      )!;
      // unsloth's version is the better known: the family shows it.
      w.hub.lists['unsloth/text-to-image'] = [
        for (final r in w.hub.lists['unsloth/text-to-image']!)
          r.id == 'unsloth/Z-Image-Turbo-GGUF'
              ? HfRepoSummary(
                  id: r.id,
                  downloads: 1000000000,
                  likes: r.likes,
                  license: r.license,
                  baseModels: r.baseModels,
                  pipelineTag: r.pipelineTag,
                  lastModified: r.lastModified,
                  tags: r.tags,
                )
              : r,
      ];
      final snap = await w.read(w.container(now: _room(9 * gib)));

      final family = [
        for (final r in snap.ranked)
          if (r.$1.familyKey == 'zimageturbo') r,
      ];
      expect(family, hasLength(1));
      final (row, verdict) = family.single;
      expect(row.id, 'gguf:recipe:z-image-turbo');
      expect(verdict.fit, Fit.notFor);
      expect(verdict.label, HfHubClient.gatedReason);
      expect(row.licence.gated, isTrue);
    });

    test('a GGUF version whose VAE comes from a private repository is not '
        'offered (ruling R33)', () async {
      final w = _World();
      const tongyi =
          'https://huggingface.co/Tongyi-MAI/Z-Image-Turbo/resolve/'
          'main';
      w.templates = _templates(
        extra: [
          _workflow(
            'own_repo_turbo',
            model: 'Own Turbo',
            usage: 50,
            files: const [
              (
                'diffusion_models',
                'z_image_turbo_fp8.safetensors',
                '$tongyi/z_image_turbo_fp8.safetensors',
              ),
              (
                'vae',
                'ae.safetensors',
                'https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/'
                    'split_files/vae/ae.safetensors',
              ),
            ],
          ),
        ],
      );
      w.hub.repos['Tongyi-MAI/Z-Image-Turbo'] = _summary(
        'Tongyi-MAI/Z-Image-Turbo',
        likes: 4000,
      );
      w.hub.repos['Comfy-Org/Z-Image-Turbo'] = HfHubClient.parseRepo(
        _fixture(
          'hf_repo_z_image_turbo.json',
        ).replaceFirst('"private": false', '"private": true'),
      )!;
      w.hub.sizes.addAll({
        // Too big to run whole: a GGUF version offered would take the family.
        'Tongyi-MAI/Z-Image-Turbo/z_image_turbo_fp8.safetensors': 30 * gib,
        'Comfy-Org/Z-Image-Turbo/split_files/vae/ae.safetensors': 335304388,
      });
      final snap = await w.read(w.container());

      expect(_row(snap, 'gguf:comfy:own_repo_turbo'), isNull);
      expect(_verdict(snap, 'comfy:own_repo_turbo').fit, Fit.slow);
    });

    test('only the replaced model\'s repository gated: the GGUF version, '
        'its other files public, is offered (ruling R33)', () async {
      final w = _World();
      const tongyi =
          'https://huggingface.co/Tongyi-MAI/Z-Image-Turbo/resolve/'
          'main';
      w.templates = _templates(
        extra: [
          _workflow(
            'own_repo_turbo',
            model: 'Own Turbo',
            usage: 50,
            files: const [
              (
                'diffusion_models',
                'z_image_turbo_fp8.safetensors',
                '$tongyi/z_image_turbo_fp8.safetensors',
              ),
              (
                'vae',
                'ae.safetensors',
                'https://huggingface.co/Comfy-Org/Z-Image-Turbo/resolve/main/'
                    'split_files/vae/ae.safetensors',
              ),
            ],
          ),
        ],
      );
      w.hub.repos['Tongyi-MAI/Z-Image-Turbo'] = HfHubClient.parseRepo(
        jsonEncode({
          'id': 'Tongyi-MAI/Z-Image-Turbo',
          'likes': 4000,
          'gated': 'auto',
          'private': false,
          'tags': ['license:apache-2.0'],
        }),
      )!;
      w.hub.sizes.addAll({
        'Tongyi-MAI/Z-Image-Turbo/z_image_turbo_fp8.safetensors': 6 * gib,
        'Comfy-Org/Z-Image-Turbo/split_files/vae/ae.safetensors': 335304388,
      });
      final snap = await w.read(w.container());

      final row = _row(snap, 'gguf:comfy:own_repo_turbo')!;
      expect(_verdict(snap, row.id).fit, Fit.fitsNow);
      expect(row.licence.gated, isFalse);
      expect(_row(snap, 'comfy:own_repo_turbo'), isNull);
    });

    test('with the GPU free the full Z-Image Turbo keeps the family, and its '
        'row carries the GGUF version, Q8_0, with the other quants', () async {
      final w = _World();
      final snap = await w.read(w.container());

      final z = _row(snap, 'recipe:z-image-turbo')!;
      expect(_row(snap, 'gguf:recipe:z-image-turbo'), isNull);
      expect(z.kind, SuggestionKind.pipeline);
      expect(z.variant?.quant, 'Q8_0');
      expect(z.variant?.repo, 'unsloth/Z-Image-Turbo-GGUF');
      expect(
        [for (final o in z.otherQuants) o.quant],
        ['Q6_K', 'Q5_K_M', 'Q4_K_M'],
      );
      expect(z.sources, contains(SuggestionSource.unsloth));
      // Still the full model: its size, its peak, its own loaders.
      final recipe = catalogEntryById('z-image-turbo')!;
      expect(z.downloadBytes, recipe.downloadBytes);
      expect(z.peakVramBytes, recipe.peakVramBytes);
      expect(entryOf(z).comfyNodes, recipe.comfyNodes);
      expect(_verdict(snap, z.id).fit, Fit.fitsNow);
    });

    test('Z-Image Turbo: its text encoder outweighs every quant, so all need '
        '9 GB and the variant is Q8_0, never Q6_K', () async {
      final w = _World();
      final nine = await w.read(w.container(now: _room(9 * gib)));
      final row = _row(nine, 'gguf:recipe:z-image-turbo')!;
      expect(_row(nine, 'recipe:z-image-turbo'), isNull);
      expect(row.kind, SuggestionKind.variant);
      expect(row.variant!.quant, 'Q8_0');
      expect(row.variant!.repo, 'unsloth/Z-Image-Turbo-GGUF');
      expect(_verdict(nine, row.id).fit, Fit.fitsNow);
      // qwen_3_4b (7,5 GB) and 1,5 GB: whatever the quant.
      expect(row.peakVramBytes, 8044982048 + gib * 3 ~/ 2);

      // With 8 GB none fits now: Q8_0 would wait for the GPU, and the better
      // known pipeline, waiting too, keeps the family.
      final eight = await w.read(w.container(now: _room(8 * gib)));
      expect(_row(eight, 'gguf:recipe:z-image-turbo'), isNull);
      expect(_verdict(eight, 'recipe:z-image-turbo').fit, Fit.fitsWhenStopped);
    });

    test('a GGUF version is ready with one of its quantizations and the '
        'pipeline\'s other files on the disk', () async {
      final w = _World();
      final index = ModelFolderIndex(
        rootExists: true,
        files: [
          IndexedFile(
            folder: 'text_encoders',
            relPath: 'qwen_3_4b.safetensors',
            bytes: 8044982048,
          ),
          IndexedFile(
            folder: 'vae',
            relPath: 'ae.safetensors',
            bytes: 335304388,
          ),
          IndexedFile(
            folder: 'unet',
            relPath: 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf',
            bytes: 5387973696,
          ),
        ],
      );
      final snap = await w.read(w.container(now: _room(9 * gib), index: index));
      // Ready, it goes to «Funzioni»: the family shows the pipeline.
      expect(_row(snap, 'gguf:recipe:z-image-turbo'), isNull);
      expect(_verdict(snap, 'recipe:z-image-turbo').fit, Fit.fitsWhenStopped);
    });

    test('a repository with 5 likes is never among lookOnly; one with 111 '
        'is, with no size', () async {
      final w = _World();
      // The most liked of ComfyUI's list, gated.
      w.hub.lists['Comfy-Org/text-to-image'] = [
        for (final r in w.hub.lists['Comfy-Org/text-to-image']!)
          r.id == 'Comfy-Org/MiniMax-H3'
              ? HfRepoSummary(
                  id: r.id,
                  downloads: r.downloads,
                  likes: r.likes,
                  gated: true,
                  license: r.license,
                  baseModels: r.baseModels,
                  tags: r.tags,
                )
              : r,
      ];
      final snap = await w.read(w.container());
      final ids = [for (final s in snap.lookOnly) s.id];
      expect(ids, isNot(contains('hf:unsloth/Z-Image-Turbo')));
      expect(ids, contains('hf:unsloth/Qwen-Image-2.1-Turbo-GGUF'));
      expect(ids, isNot(contains('hf:Comfy-Org/MiniMax-H3')));
      final known = [
        for (final s in snap.lookOnly)
          popularity(
            hfDownloads: s.hf!.downloads,
            hfLikes: s.hf!.likes,
            hbStars: s.hb?.stars ?? 0,
          ),
      ];
      expect(known, [...known]..sort((a, b) => b.compareTo(a)));
      // The pipelines' and variants' repositories are rows of their own.
      expect(ids, isNot(contains('hf:Comfy-Org/Z-Image-Turbo')));
      expect(ids, isNot(contains('hf:unsloth/Z-Image-Turbo-GGUF')));
      for (final s in snap.lookOnly) {
        expect(s.kind, SuggestionKind.lookOnly);
        expect(s.downloadBytes, isNull, reason: s.id);
        expect(s.hf!.likes, greaterThanOrEqualTo(20), reason: s.id);
      }
    });

    test('Hugging Face\'s sizes reach the workflow\'s files: one on the disk '
        'at another size is no file of it', () async {
      final w = _World();
      w.templates = _templates(extra: [_wanGgufEncoder()]);
      // This machine's folder, its wan2.2_vae.safetensors one byte longer:
      // another file with the same name.
      final index = ModelFolderIndex(
        rootExists: true,
        files: [
          for (final f in thisMachineIndex.files)
            f.relPath == 'wan2.2_vae.safetensors'
                ? IndexedFile(
                    folder: f.folder,
                    relPath: f.relPath,
                    bytes: f.bytes + 1,
                  )
                : f,
        ],
      );
      final snap = await w.read(w.container(index: index));

      final wan = _row(snap, _handMadeWan)!;
      expect(
        {for (final f in wan.template!.files) f.name: f.bytes},
        {
          'wan2.2_ti2v_5B_fp16.safetensors': 9999658848,
          'umt5-xxl-encoder-Q5_K_M.gguf': 4145878880,
          'wan2.2_vae.safetensors': 1409400960,
        },
      );
      expect(wan.function, ImageFunction.textToVideo);
      expect(wan.downloadBytes, 9999658848 + 4145878880 + 1409400960);
      // A video: the model and its VAE, 1,5 GB and 3 GB more.
      expect(
        wan.peakVramBytes,
        9999658848 + 1409400960 + gib * 3 ~/ 2 + 3 * gib,
      );
      expect(wan.hf!.id, 'Comfy-Org/Wan-2.2');
      expect(wan.variant, isNull);
      expect(wan.otherQuants, isEmpty);
      expect(wan.sources, {
        SuggestionSource.comfy,
        SuggestionSource.huggingFace,
      });
    });

    test('a workflow whose sizes Hugging Face did not say is not suggested: '
        'never a row of «0 GB»', () async {
      final w = _World();
      w.templates = _templates(extra: [_wanGgufEncoder()]);
      w.hub.failing.add('paths city96/umt5-xxl-encoder-gguf');
      final snap = await w.read(w.container());

      expect(_row(snap, _handMadeWan), isNull);
      for (final (s, _) in snap.ranked) {
        expect(s.downloadBytes, greaterThan(0), reason: s.id);
      }
      final hf = _source(snap, SuggestionSource.huggingFace);
      expect(hf.failed, isTrue);
      expect(hf.fromCache, isFalse);
    });

    test('not-for-all-audiences: never a pipeline, never a variant', () async {
      final w = _World();
      // One repository under its two names.
      final wan = _tagged(
        w.hub.repos['Comfy-Org/Wan-2.2']!,
        'not-for-all-audiences',
      );
      w.hub.repos['Comfy-Org/Wan_2.2_ComfyUI_Repackaged'] = wan;
      w.hub.repos['Comfy-Org/Wan-2.2'] = wan;
      w.hub.lists['unsloth/text-to-image'] = [
        for (final r in w.hub.lists['unsloth/text-to-image']!)
          r.id == 'unsloth/Z-Image-Turbo-GGUF'
              ? _tagged(r, 'not-for-all-audiences')
              : r,
      ];
      final snap = await w.read(w.container(now: _room(9 * gib)));

      expect(_row(snap, 'recipe:wan22-ti2v-5b'), isNull);
      expect(_row(snap, 'gguf:recipe:z-image-turbo'), isNull);
      expect(_row(snap, 'recipe:z-image-turbo'), isNotNull);
      final look = [for (final s in snap.lookOnly) s.id];
      expect(look, isNot(contains('hf:Comfy-Org/Wan-2.2')));
      expect(look, isNot(contains('hf:unsloth/Z-Image-Turbo-GGUF')));
    });

    test('a repository Hugging Face calls private is never suggested, and '
        'its GGUF tree is never asked', () async {
      final w = _World();
      w.hub.repos['Comfy-Org/Qwen-Image'] = HfHubClient.parseRepo(
        jsonEncode({
          'id': 'Comfy-Org/Qwen-Image',
          'gated': false,
          'private': true,
          'tags': ['license:apache-2.0', 'base_model:Qwen/Qwen-Image-2512'],
        }),
      )!;
      final snap = await w.read(w.container());
      expect(_ids(snap).where((id) => id.contains('qwen-image-2512')), isEmpty);
      expect(
        w.calls,
        isNot(contains('tree unsloth/Qwen-Image-2512-GGUF main')),
      );
      expect(w.calls, contains('tree unsloth/Z-Image-Turbo-GGUF main'));
    });

    test('a file served from the original repository links unsloth by that '
        'repository\'s own id', () async {
      final w = _World();
      const tongyi =
          'https://huggingface.co/Tongyi-MAI/Z-Image-Turbo/resolve/'
          'main';
      w.templates = _templates(
        extra: [
          _workflow(
            'own_repo_turbo',
            model: 'Own Turbo',
            usage: 50,
            files: const [
              (
                'diffusion_models',
                'z_image_turbo_fp8.safetensors',
                '$tongyi/z_image_turbo_fp8.safetensors',
              ),
              ('vae', 'ae.safetensors', '$tongyi/vae/ae.safetensors'),
            ],
          ),
        ],
      );
      // An original's card names no base.
      w.hub.repos['Tongyi-MAI/Z-Image-Turbo'] = _summary(
        'Tongyi-MAI/Z-Image-Turbo',
        likes: 4000,
      );
      w.hub.sizes.addAll({
        // Too big to run whole: the GGUF version is the row.
        'Tongyi-MAI/Z-Image-Turbo/z_image_turbo_fp8.safetensors': 30 * gib,
        'Tongyi-MAI/Z-Image-Turbo/vae/ae.safetensors': 335304388,
      });
      final snap = await w.read(w.container());

      final row = _row(snap, 'gguf:comfy:own_repo_turbo')!;
      expect(row.variant!.repo, 'unsloth/Z-Image-Turbo-GGUF');
      expect(row.variant!.baseModel, 'Tongyi-MAI/Z-Image-Turbo');
      expect(row.template?.name, 'own_repo_turbo');
    });
  });

  group('the cache', () {
    test('gated and private go to the cache as they were said, and one '
        'missing there reads true', () async {
      final w = _World();
      final before = await w.read(w.container(now: _room(9 * gib)));
      expect(_ids(before), contains('recipe:qwen-image-2512'));

      final root = jsonDecode(w.cacheFile.readAsStringSync());
      final summaries = _summariesIn(root).toList();
      expect(summaries, isNotEmpty);
      for (final s in summaries) {
        expect(s, containsPair('gated', false), reason: '${s['id']}');
        expect(s, containsPair('private', false), reason: '${s['id']}');
      }
      // Wan 2.2's word loses its «gated»; ComfyUI's Qwen-Image and
      // unsloth's Z-Image GGUF their «private».
      for (final s in summaries) {
        if (s['id'] == 'Comfy-Org/Wan-2.2') s.remove('gated');
        if (s['id'] == 'Comfy-Org/Qwen-Image') s.remove('private');
        if (s['id'] == 'unsloth/Z-Image-Turbo-GGUF') s.remove('private');
      }
      w.cacheFile.writeAsStringSync(jsonEncode(root));

      w.forget();
      w.today = w.today.add(const Duration(hours: 1));
      final snap = await w.read(w.container(now: _room(9 * gib)));
      expect(w.calls, isEmpty);
      final wan = _verdict(snap, 'recipe:wan22-ti2v-5b');
      expect(wan.fit, Fit.notFor);
      expect(wan.label, HfHubClient.gatedReason);
      // A private repository is never suggested, and links nothing: the
      // pipeline keeps its family.
      expect(_ids(snap).where((id) => id.contains('qwen-image-2512')), isEmpty);
      expect(_row(snap, 'gguf:recipe:z-image-turbo'), isNull);
      expect(_row(snap, 'recipe:z-image-turbo'), isNotNull);
    });

    test('a workflow new since the last look gets its sizes: a paths-info '
        'that asked fewer files is asked again, nothing else', () async {
      final w = _World();
      w.templates = _templates(extra: [_wanGgufEncoder()]);
      await w.read(w.container());

      const wan22 =
          'https://huggingface.co/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/'
          'resolve/main/split_files';
      w.templates = _templates(
        extra: [
          _wanGgufEncoder(),
          _workflow(
            'wan22_extra',
            model: 'Extra',
            files: const [
              (
                'diffusion_models',
                'wan2.2_extra_fp16.safetensors',
                '$wan22/diffusion_models/wan2.2_extra_fp16.safetensors',
              ),
              (
                'vae',
                'wan2.2_vae.safetensors',
                '$wan22/vae/wan2.2_vae.safetensors',
              ),
            ],
          ),
        ],
      );
      w.hub.sizes['Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/'
              'diffusion_models/wan2.2_extra_fp16.safetensors'] =
          5 * gib;
      w.forget();
      w.today = w.today.add(const Duration(hours: 1));
      final snap = await w.read(w.container());

      expect(w.calls, [
        'paths Comfy-Org/Wan_2.2_ComfyUI_Repackaged main '
            'split_files/diffusion_models/wan2.2_extra_fp16.safetensors,'
            'split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors,'
            'split_files/vae/wan2.2_vae.safetensors',
      ]);
      expect(
        _row(snap, 'comfy:wan22_extra')!.downloadBytes,
        5 * gib + 1409400960,
      );
      expect(_ids(snap), contains(_handMadeWan));
    });

    test('a cache that is no cache is read as none', () async {
      final w = _World();
      w.cacheFile.parent.createSync(recursive: true);
      w.cacheFile.writeAsStringSync('{"schema": 1, "entries": [1, 2]}');
      final snap = await w.read(w.container());
      expect(w.calls, isNotEmpty);
      expect(_ids(snap), contains('recipe:wan22-ti2v-5b'));
    });
  });
}
