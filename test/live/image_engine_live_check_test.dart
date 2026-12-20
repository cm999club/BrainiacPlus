/// The image engine, live check (spec 2026-11-23-image-engine-deck, §19):
/// what the app's own providers read of this machine, one line per read —
/// the `comfyui` container through the Docker door, ComfyUI's
/// `/system_stats` and `/queue`, its workflows and its nodes, then one list
/// of Hugging Face and one search of Hugging Bay — and one «Prova» of
/// SD 1.5 at 512² through the app's own trial controller, with its line.
///
/// Skipped unless `IMAGE_ENGINE_LIVE=1`, so the normal suite and the gates
/// ignore it:
///
///   IMAGE_ENGINE_LIVE=1 flutter test test/live/image_engine_live_check_test.dart
///
/// It needs ComfyUI on at 127.0.0.1:8188 (the card's «Avvia», or `docker
/// start comfyui`) and SD 1.5 in its models folder
/// (`~/ai/models/comfyui/checkpoints/sd15/v1-5-pruned-emaonly-fp16.safetensors`):
/// it starts, stops, restarts and installs nothing.
///
/// The GPU runs one inference at a time. The trial refuses to start — it
/// fails and says why, never waits and never stops anyone — while the GPU
/// holds 4 GiB or more (an engine loaded, or ComfyUI keeping a model: its
/// card has «Libera la VRAM»), while a live check of the agent runs, or
/// while ComfyUI's queue has a job. Once started it takes the GPU for
/// seconds (on ROCm the first time a minute or two more, while MIOpen
/// compiles its kernels), saves its image where the card's «Prova» does
/// (`~/ai/outputs/brainiac/prova_sd15_*.png`) and frees ComfyUI's VRAM at
/// the end, as the app's trial always does.
///
/// Every provider and client is the app's own, over the real network.
/// Moved aside only where they would leave a trace: the settings are a seed
/// in memory (ComfyUI as the image engine, at its default address), the
/// image engine's cache goes to a temporary folder (nothing is written in
/// ~/.brainiac, and every read asks ComfyUI) and the prefs stay in memory
/// (the trial's measure is not kept in `image_recipe_vram_v1`). Hugging
/// Face and Hugging Bay are asked once each, anonymously, with nothing of
/// the machine.
///
/// Every read goes to the log as `IMAGE-ENGINE-LIVE …`.
@Tags(['live'])
// A trial may take its 5 minutes; the first on ROCm compiles kernels.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/image_engine/io/image_engine_cache.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_trial_controller.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/trial_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'live_guards.dart';

const String _skipReason =
    'live check — IMAGE_ENGINE_LIVE=1 flutter test '
    'test/live/image_engine_live_check_test.dart';

/// Where the app looks for ComfyUI unless told otherwise.
const String _endpoint = ComfyUiClient.defaultBaseUrl;

/// The most the GPU may hold for the trial to start: the desktop alone
/// takes well under a gigabyte, any engine or model loaded far more.
const int _freeGpuLimit = 4 * 1024 * 1024 * 1024;

// ignore: avoid_print
void _log(String line) => print('IMAGE-ENGINE-LIVE $line');

class _NoStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NoStorage()) {
    state = seed;
  }
}

/// «2.1 s» since [clock] started.
String _took(Stopwatch clock) =>
    '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';

/// [bytes] in GiB, one decimal.
String _gib(int bytes) => (bytes / (1 << 30)).toStringAsFixed(1);

/// What ComfyUI said of itself: its versions and devices.
String _statsLine(ComfySystemStats? stats) {
  if (stats == null) return 'no answer';
  return [
    'ComfyUI ${stats.version ?? '—'}',
    'templates ${stats.templatesVersion ?? '—'}',
    'frontend ${stats.frontendVersion ?? '—'}',
    'PyTorch ${stats.pytorch ?? '—'}',
    for (final d in stats.devices)
      '${d.type}:${d.index} ${d.name}, ${_gib(d.vramFree)} of '
          '${_gib(d.vramTotal)} GiB free',
  ].join(' · ');
}

/// What Docker said of the container: whose it is, whether it runs, its
/// ports and image; or why Docker said nothing.
String _lookupLine(ContainerLookup lookup) {
  final info = lookup.info;
  return [
    lookup.verdict.name,
    ?lookup.reason,
    if (info != null) ...[
      info.running
          ? 'running'
          : 'stopped (${info.status}, exit ${info.exitCode ?? '—'})',
      'service ${info.service ?? '—'}',
      'ports ${info.publishedPorts.isEmpty ? '—' : info.publishedPorts.join(', ')}',
      ?info.image,
    ],
  ].join(' · ');
}

/// The nodes of this boot of ComfyUI.
String _nodesLine(NodeFacts? facts, Stopwatch clock) {
  if (facts == null) return 'not read';
  final packs = facts.customPacks.toList()..sort();
  return [
    '${facts.nodes.length} in all',
    '${facts.apiNodes.length} partner',
    'packs ${packs.isEmpty ? '—' : packs.join(', ')}',
    'UnetLoaderGGUF '
        '${facts.nodes.contains('UnetLoaderGGUF') ? 'loaded' : 'missing'}',
    'in ${_took(clock)}',
  ].join(' · ');
}

/// The templates of one read: how many, how many run here alone, how many
/// had their workflow read, and from where.
String _templatesLine(
  TemplatesSnapshot? snapshot,
  List<ComfyTemplate> local,
  Stopwatch clock,
) {
  if (snapshot == null) return 'not read';
  return [
    'version ${snapshot.version.isEmpty ? '—' : snapshot.version}',
    '${snapshot.templates.length} in the index',
    '${snapshot.skipped} skipped',
    '${local.length} local',
    '${local.where((t) => t.workflowRead).length} workflows read',
    snapshot.fromCache ? 'from the cache' : 'from ComfyUI',
    'in ${_took(clock)}',
  ].join(' · ');
}

/// One list of Hugging Face.
String _hubLine(List<HfRepoSummary>? repos, Stopwatch clock) {
  if (repos == null) return 'no answer';
  return [
    '${repos.length} of Comfy-Org text-to-image',
    for (final r in repos)
      '${r.id} ${r.downloads} downloads${r.gated ? ' (gated)' : ''}',
    'in ${_took(clock)}',
  ].join(' · ');
}

/// One search of Hugging Bay.
String _bayLine(List<HbArtifact>? rows, Stopwatch clock) {
  if (rows == null) return 'no answer';
  return [
    '${rows.length} of text-to-image',
    for (final a in rows)
      '${a.repo} ${a.downloads} downloads${a.gated ? ' (gated)' : ''}',
    'in ${_took(clock)}',
  ].join(' · ');
}

/// How the trial ended: its card's result line, where it is saved and
/// whether ComfyUI let its VRAM go; or why it did not end well.
String _trialLine(TrialState end) {
  final result = end.result;
  if (result == null) return trialLineOf(end) ?? 'no end';
  return [
    trialResultLine(result),
    result.savedAs,
    if (end.freed) kTrialFreed,
  ].join(' · ');
}

void main() {
  final live = Platform.environment['IMAGE_ENGINE_LIVE'] == '1';

  group('image engine live check', skip: live ? null : _skipReason, () {
    late Directory scratch;
    late ProviderContainer c;

    setUpAll(() {
      // The real network, not flutter_test's: nothing installs the mock
      // client unless a widget binding starts, but say it.
      HttpOverrides.global = null;
      // The prefs in memory: the trial's measure stays here.
      SharedPreferences.setMockInitialValues({});
      scratch = Directory.systemTemp.createTempSync('image_engine_live_');
      c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              const ExtendedAppSettings(
                imageBackend: ExtendedAppSettings.imageBackendComfyui,
                imageEndpoint: _endpoint,
              ),
            ),
          ),
          // The app's cache, on a folder of the check's own: nothing in
          // ~/.brainiac, and no read answered by an older one.
          imageEngineCacheProvider.overrideWithValue(
            ImageEngineCache(root: p.join(scratch.path, 'image_engine')),
          ),
        ],
      );
      _log('ComfyUI at $_endpoint · cache in ${scratch.path}');
    });

    tearDownAll(() {
      c.dispose();
      if (scratch.existsSync()) scratch.deleteSync(recursive: true);
    });

    test('the container, ComfyUI, its workflows and its nodes', () async {
      // The probe of the cards: /system_stats, then /queue when it answers.
      final kept = <ProviderSubscription<Object?>>[
        c.listen(comfyLiveProvider, (_, _) {}),
      ];
      final look = await c.read(comfyLiveProvider.future);
      _log('system_stats: ${_statsLine(look.stats)}');
      final queue = look.queue;
      final jobs = queue == null
          ? 'no answer'
          : '${queue.running} running, ${queue.pending} waiting';
      _log('queue: $jobs');

      // What Docker says of the container: whose it is, and its ports.
      kept.add(c.listen(comfyContainerLookupProvider, (_, _) {}));
      final lookup = await c.read(comfyContainerLookupProvider.future);
      _log('container: ${_lookupLine(lookup)}');

      expect(
        look.stats,
        isNotNull,
        reason:
            'ComfyUI does not answer at $_endpoint: start it (the card\'s '
            '«Avvia», or `docker start comfyui`) and run the check again',
      );
      expect(
        lookup.verdict,
        ContainerVerdict.ours,
        reason: lookup.reason ?? 'the comfyui container is not ours',
      );

      // Its nodes: /object_info, once for this boot of ComfyUI.
      kept.add(c.listen(comfyNodeFactsProvider, (_, _) {}));
      var clock = Stopwatch()..start();
      final facts = await c.read(comfyNodeFactsProvider.future);
      _log('nodes: ${_nodesLine(facts, clock)}');
      expect(facts, isNotNull, reason: '/object_info was not read');
      expect(facts!.nodes, isNotEmpty);

      // Its built-in workflows: the index, then the workflow of every local
      // one, four at a time, into the check's own cache.
      kept.add(c.listen(comfyTemplatesProvider, (_, _) {}));
      clock = Stopwatch()..start();
      final snapshot = await c.read(comfyTemplatesProvider.future);
      final local = [
        for (final t in snapshot?.templates ?? const <ComfyTemplate>[])
          if (isLocalTemplate(t, facts)) t,
      ];
      _log('templates: ${_templatesLine(snapshot, local, clock)}');
      expect(snapshot, isNotNull, reason: 'the templates were not read');
      expect(snapshot!.fromCache, isFalse);
      expect(local.where((t) => t.workflowRead), isNotEmpty);

      for (final k in kept) {
        k.close();
      }
    });

    test('Hugging Face and Hugging Bay, once each', () async {
      var clock = Stopwatch()..start();
      final repos = await c
          .read(hfHubClientProvider)
          .list(author: 'Comfy-Org', pipelineTag: 'text-to-image', limit: 5);
      _log('huggingface: ${_hubLine(repos, clock)}');
      clock = Stopwatch()..start();
      final rows = await c
          .read(huggingBayClientProvider)
          .search(task: 'text-to-image', limit: 5);
      _log('huggingbay: ${_bayLine(rows, clock)}');
      expect(repos, isNotNull, reason: 'Hugging Face did not answer');
      expect(repos, isNotEmpty);
      expect(rows, isNotNull, reason: 'Hugging Bay did not answer');
    });

    test('one trial of SD 1.5 at 512²', () async {
      final recipe = catalogEntryById('sd15')!;

      // The GPU first: never a trial beside another inference.
      await requireNoAgentRun();
      await requireVramUnder(
        _freeGpuLimit,
        used: () async {
          final profile = await c.read(machineProfileProvider.future);
          final maker = profile.gpu?.maker ?? GpuMaker.none;
          return (await c.read(machineProbeProvider).gpuVram(maker))?.used;
        },
      );
      await requireComfyIdle(
        queue: () => c.read(comfyClientProvider)(_endpoint).queue(),
      );

      // What the big card keeps alive while a trial runs: the models folder
      // and the loaders' files (through the recipes' states), and the nodes
      // the trial checks its graph against.
      final kept = <ProviderSubscription<Object?>>[
        c.listen(recipeStatesProvider, (_, _) {}),
        c.listen(comfyNodeFactsProvider, (_, _) {}),
      ];
      await c.read(modelFolderIndexProvider.future);
      final state = c
          .read(recipeStatesProvider)
          .valueOrNull
          ?.where((s) => s.recipe.id == recipe.id)
          .firstOrNull;
      _log(
        'recipe ${recipe.id}: '
        '${state == null ? 'not read' : (state.ready ? 'ready' : 'not ready')}',
      );

      kept.add(
        c.listen<TrialState>(imageTrialProvider, (before, now) {
          if (now.phase == before?.phase) return;
          final line = trialLineOf(now);
          _log('trial: ${now.phase?.name}${line == null ? '' : ' · $line'}');
        }),
      );
      final clock = Stopwatch()..start();
      await c.read(imageTrialProvider.notifier).run(recipe);
      final end = c.read(imageTrialProvider);
      _log('trial ${recipe.id}: ${_trialLine(end)} (${_took(clock)} in all)');
      for (final k in kept) {
        k.close();
      }

      expect(end.phase, TrialPhase.done, reason: end.error);
      final result = end.result!;
      expect((result.width, result.height), (512, 512));
      expect(result.video, isFalse);
      expect(result.bytes, isNotEmpty);
    });
  });
}
