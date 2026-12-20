import 'dart:async';

import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/io/hf_file_download.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/local_ai_installer.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart'
    show OllamaModel;
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_jobs_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/model_catalog/machine_fixtures.dart';
import 'images_fakes.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// A clock the test moves by hand.
class _Clock {
  DateTime now = DateTime(2026, 11, 20, 18);
  DateTime call() => now;
}

/// The disk asked about, and the answer.
class _DiskProbe extends FakeMachineProbe {
  _DiskProbe({super.diskFree});

  final asked = <String>[];

  @override
  Future<int?> diskFreeBytes(String path) {
    asked.add(path);
    return super.diskFreeBytes(path);
  }
}

/// An Ollama install that ends when the test says.
class _Installer extends LocalAiInstaller {
  final runs = <LocalAiInstallMethod>[];
  final done = Completer<LocalAiCommandResult>();

  @override
  Future<LocalAiCommandResult> installOllama({
    required LocalAiInstallMethod method,
  }) {
    runs.add(method);
    return done.future;
  }
}

/// A pull client that breaks before Ollama is asked.
class _BrokenPullClient extends FakeOllamaPullClient {
  @override
  OllamaPull pull(String model) => throw StateError('rotto');
}

/// Lets the queued events and microtasks run.
Future<void> _settle() async {
  for (var i = 0; i < 3; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const _tag = 'qwen3-vl:4b';
final _key = ModelDownloads.ollamaKey(_tag);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// A container with nothing real: [client] pulls, [clock] ticks, [probe]
  /// says the disk, `/api/show` answers [show].
  ({
    ProviderContainer c,
    _DiskProbe probe,
    _Installer installer,
    List<int> reads,
  })
  setup({
    required FakeOllamaPullClient client,
    _Clock? clock,
    int? diskFree = 1870 * gib,
    Object? Function(String model)? show,
    ExtendedAppSettings settings = const ExtendedAppSettings(
      aiBackendPreset: 'ds4',
    ),
    FakeHfFileDownloader? hf,
    List<Override> extra = const [],
  }) {
    final probe = _DiskProbe(diskFree: diskFree);
    final installer = _Installer();
    final reads = <int>[0];
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        ollamaPullClientProvider.overrideWithValue(client),
        hfFileDownloaderProvider.overrideWithValue(
          hf ?? FakeHfFileDownloader(),
        ),
        downloadClockProvider.overrideWithValue((clock ?? _Clock()).call),
        machineProbeProvider.overrideWithValue(probe),
        ollamaAdminProvider.overrideWithValue(
          OllamaAdmin(
            getJson: (_) async => null,
            postJson: (url, body) async =>
                url.path == '/api/show' ? show?.call('${body['model']}') : null,
            deleteJson: (_, _) async => false,
          ),
        ),
        ollamaInventoryRefreshProvider.overrideWithValue(null),
        localAiInstallerProvider.overrideWithValue(installer),
        ollamaAvailableModelsProvider.overrideWith((ref, url) async {
          reads[0]++;
          return const <OllamaModel>[];
        }),
        ...extra,
      ],
    );
    addTearDown(c.dispose);
    return (c: c, probe: probe, installer: installer, reads: reads);
  }

  test('one download at a time: a second pull while one runs is refused '
      'without asking Ollama', () async {
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client).c;
    final downloads = c.read(modelDownloadsProvider.notifier);

    final first = downloads.pullOllama(_tag);
    await _settle();
    final second = await downloads.pullOllama('gemma4:12b');

    expect(second.ok, isFalse);
    expect(second.cancelled, isFalse);
    expect(second.reason, 'Un altro scaricamento è in corso: qwen3-vl:4b');
    expect(client.calls, [_tag]);
    expect(c.read(modelDownloadsProvider).failures, isEmpty);

    client.pulls.single.finish(const PullDone());
    expect((await first).ok, isTrue);
    expect(c.read(modelDownloadsProvider).busy, isFalse);
  });

  test('progress reads 2,1 di 5,8 GB', () async {
    final clock = _Clock();
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client, clock: clock).c;
    final start = clock.now;

    unawaited(c.read(modelDownloadsProvider.notifier).pullOllama(_tag));
    await _settle();
    final job = c.read(modelDownloadsProvider).running!;
    expect(job.key, _key);
    expect(job.kind, DownloadKind.ollama);
    expect(job.label, _tag);
    expect(job.startedAt, start);

    client.pulls.single.emit(
      const PullProgress(
        status: 'pulling 7f2b',
        doneBytes: 2254857830,
        totalBytes: 6227702579,
      ),
    );
    await _settle();

    final running = c.read(modelDownloadsProvider).running!;
    expect(running.status, 'pulling 7f2b');
    expect(
      running.progressLineAt(start.add(const Duration(seconds: 40))),
      '2,1 di 5,8 GB · 36 % · circa 1 min',
    );
  });

  test('progress is throttled', () async {
    final clock = _Clock();
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client, clock: clock).c;
    unawaited(c.read(modelDownloadsProvider.notifier).pullOllama(_tag));
    await _settle();

    var changes = 0;
    final sub = c.listen(modelDownloadsProvider, (_, _) => changes++);
    addTearDown(sub.close);
    for (var i = 1; i <= 3; i++) {
      client.pulls.single.emit(
        PullProgress(status: 'pulling a', doneBytes: 100 * i, totalBytes: 1000),
      );
      await _settle();
      clock.now = clock.now.add(const Duration(milliseconds: 100));
    }
    expect(changes, 1);
    expect(c.read(modelDownloadsProvider).running!.doneBytes, 100);

    // A quarter of a second after the last change, the next one shows.
    client.pulls.single.emit(
      const PullProgress(status: 'pulling a', doneBytes: 400, totalBytes: 1000),
    );
    await _settle();
    expect(changes, 2);
    expect(c.read(modelDownloadsProvider).running!.doneBytes, 400);
  });

  test('Annulla ends the job with no failure on the row', () async {
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client).c;
    final pending = c.read(modelDownloadsProvider.notifier).pullOllama(_tag);
    await _settle();

    c.read(modelDownloadsProvider.notifier).cancel();
    final outcome = await pending;

    expect(outcome.cancelled, isTrue);
    expect(outcome.ok, isFalse);
    final state = c.read(modelDownloadsProvider);
    expect(state.running, isNull);
    expect(state.failures, isEmpty);
    expect(client.pulls.single.cancelled, isTrue);
  });

  test('a failure stays on its row, and a new pull of that row clears '
      'it', () async {
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client).c;
    final downloads = c.read(modelDownloadsProvider.notifier);

    final first = downloads.pullOllama(_tag);
    await _settle();
    client.pulls.single.finish(
      const PullFailed('Ollama: pull model manifest: file does not exist'),
    );
    final outcome = await first;
    expect(outcome.ok, isFalse);
    expect(outcome.reason, 'Ollama: pull model manifest: file does not exist');
    final failures = c.read(modelDownloadsProvider).failures;
    expect(failures, {
      _key:
          'Scaricamento interrotto: Ollama: pull model manifest: file does '
          'not exist.',
    });
    // Ollama's partial layers are its own business: no promise to resume.
    expect(failures[_key], isNot(contains('Riprova')));
    expect(c.read(modelDownloadsProvider).running, isNull);

    final retry = downloads.pullOllama(_tag);
    await _settle();
    expect(c.read(modelDownloadsProvider).failures, isEmpty);
    client.pulls.last.finish(const PullDone());
    expect((await retry).ok, isTrue);
    expect(c.read(modelDownloadsProvider).failures, isEmpty);
  });

  test('Scarica e usa writes the reader only when Ollama declares '
      'vision', () async {
    for (final (caps, reader, note) in [
      (['completion', 'vision'], _tag, null),
      (
        ['completion'],
        '',
        'Scaricato, ma Ollama lo dichiara solo testo: non lo uso per le '
            'immagini',
      ),
    ]) {
      final shown = <String>[];
      final c = setup(
        client: FakeOllamaPullClient(answer: const PullDone()),
        show: (model) {
          shown.add(model);
          return {'capabilities': caps};
        },
      ).c;

      final outcome = await c
          .read(modelDownloadsProvider.notifier)
          .pullOllama(_tag, forImages: true, useForImages: true);

      expect(outcome.ok, isTrue, reason: '$caps');
      expect(outcome.seesImages, caps.contains('vision'), reason: '$caps');
      expect(shown, [_tag], reason: '$caps');
      expect(
        c.read(extendedSettingsProvider).ollamaVisionModel,
        reader,
        reason: '$caps',
      );
      expect(c.read(modelDownloadsProvider).notes[_key], note, reason: '$caps');
    }
  });

  test('a new pull of a row clears its note', () async {
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(
      client: client,
      show: (_) => {
        'capabilities': ['completion'],
      },
    ).c;
    final downloads = c.read(modelDownloadsProvider.notifier);
    final first = downloads.pullOllama(_tag, forImages: true);
    await _settle();
    client.pulls.last.finish(const PullDone());
    await first;
    expect(c.read(modelDownloadsProvider).notes, contains(_key));

    final again = downloads.pullOllama(_tag, forImages: true);
    await _settle();
    expect(c.read(modelDownloadsProvider).notes, isEmpty);
    downloads.cancel();
    expect((await again).cancelled, isTrue);
  });

  test('a pull that is not for images does not ask what it reads', () async {
    final shown = <String>[];
    final c = setup(
      client: FakeOllamaPullClient(answer: const PullDone()),
      show: (model) {
        shown.add(model);
        return {
          'capabilities': ['completion', 'vision'],
        };
      },
    ).c;
    final outcome = await c
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag);
    expect(outcome.ok, isTrue);
    expect(outcome.seesImages, isNull);
    expect(shown, isEmpty);
    expect(c.read(extendedSettingsProvider).ollamaVisionModel, '');
  });

  test('a reader picked during the pull is kept', () async {
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(
      client: client,
      show: (_) => {
        'capabilities': ['completion', 'vision'],
      },
    ).c;
    final pending = c
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag, forImages: true, useForImages: true);
    await _settle();

    final settings = c.read(extendedSettingsProvider);
    await c
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(ollamaVisionModel: 'gemma4:12b'));
    client.pulls.single.finish(const PullDone());

    final outcome = await pending;
    expect(outcome.ok, isTrue);
    expect(outcome.seesImages, isTrue);
    expect(c.read(extendedSettingsProvider).ollamaVisionModel, 'gemma4:12b');
  });

  test('no room on the disk: nothing starts', () async {
    final client = FakeOllamaPullClient(answer: const PullDone());
    final s = setup(client: client, diskFree: 1073741824);

    final outcome = await s.c
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag, expectedBytes: 3300000000);

    expect(outcome.ok, isFalse);
    expect(
      outcome.reason,
      "Non c'è spazio: servono 3,1 GB, sul disco ne restano 1,0.",
    );
    expect(
      s.c.read(modelDownloadsProvider).failures[_key],
      "Non c'è spazio: servono 3,1 GB, sul disco ne restano 1,0.",
    );
    expect(client.calls, isEmpty);
    expect(s.c.read(modelDownloadsProvider).running, isNull);
    // Ollama's own store is the disk that counts.
    expect(s.probe.asked, ['/fake/ollama']);
  });

  test('what Ollama already had is the base of the pace', () async {
    final clock = _Clock();
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client, clock: clock).c;
    unawaited(c.read(modelDownloadsProvider.notifier).pullOllama(_tag));
    await _settle();

    clock.now = clock.now.add(const Duration(seconds: 5));
    final atBase = clock.now;
    client.pulls.single.emit(
      const PullProgress(
        status: 'pulling 7f2b',
        doneBytes: 2000,
        totalBytes: 6000,
        baseBytes: 2000,
      ),
    );
    await _settle();
    var job = c.read(modelDownloadsProvider).running!;
    expect((job.doneBytes, job.baseBytes, job.movingSince), (2000, 2000, null));

    clock.now = clock.now.add(const Duration(seconds: 1));
    client.pulls.single.emit(
      const PullProgress(
        status: 'pulling 7f2b',
        doneBytes: 2500,
        totalBytes: 6000,
        baseBytes: 2000,
      ),
    );
    await _settle();
    job = c.read(modelDownloadsProvider).running!;
    expect((job.doneBytes, job.baseBytes), (2500, 2000));
    expect(job.movingSince, atBase);
    client.pulls.single.cancel();
  });

  test('the job line paces only what the job brought', () {
    final t0 = DateTime(2026, 11, 20, 12);
    final job = DownloadJob(
      key: 'recipe:z-image-turbo',
      kind: DownloadKind.files,
      label: 'Z-Image Turbo',
      startedAt: t0,
      doneBytes: 4831838208 + 200000000,
      totalBytes: 8380286436,
      baseBytes: 4831838208,
      movingSince: t0.add(const Duration(seconds: 50)),
    );
    expect(
      job.progressLineAt(t0.add(const Duration(seconds: 60))),
      '4,7 di 7,8 GB · 60 % · circa 3 min',
    );
  });

  test('a failed or cancelled pull reads its disk again', () async {
    for (final end in const [PullFailed('rete giù'), PullCancelled()]) {
      var diskReads = 0;
      final s = setup(
        client: FakeOllamaPullClient(answer: end),
        extra: [
          diskFreeProvider.overrideWith((ref, path) async {
            diskReads++;
            return 1870 * gib;
          }),
        ],
      );
      final disk = s.c.listen(diskFreeProvider('/fake/ollama'), (_, _) {});
      addTearDown(disk.close);
      await s.c.read(diskFreeProvider('/fake/ollama').future);

      await s.c.read(modelDownloadsProvider.notifier).pullOllama(_tag);
      await s.c.read(diskFreeProvider('/fake/ollama').future);
      expect(diskReads, 2, reason: '$end');
    }
  });

  test('after a pull stopped midway its size is an upper bound', () async {
    final client = FakeOllamaPullClient(answer: const PullFailed('rete giù'));
    final s = setup(client: client, diskFree: 4 * gib);
    final downloads = s.c.read(modelDownloadsProvider.notifier);

    await downloads.pullOllama(_tag);
    expect(s.c.read(modelDownloadsProvider).pulledPartly, contains(_key));

    // Ollama may hold part of it: the whole size is at most what it needs.
    final again = await downloads.pullOllama(_tag, expectedBytes: 3300000000);
    expect(
      again.reason,
      "Non c'è spazio: servono fino a 3,1 GB più 2 di margine, sul disco "
      'ne restano 4,0.',
    );
  });

  test('a pull that ends whole is no longer partial', () async {
    final client = FakeOllamaPullClient(answer: null);
    final s = setup(client: client);
    final downloads = s.c.read(modelDownloadsProvider.notifier);

    final first = downloads.pullOllama(_tag);
    await _settle();
    client.pulls.single.cancel();
    await first;
    expect(s.c.read(modelDownloadsProvider).pulledPartly, contains(_key));

    final second = downloads.pullOllama(_tag);
    await _settle();
    client.pulls.last.finish(const PullDone());
    await second;
    expect(s.c.read(modelDownloadsProvider).pulledPartly, isEmpty);
  });

  test('room on the disk: the pull starts', () async {
    final client = FakeOllamaPullClient(answer: const PullDone());
    final s = setup(client: client);
    final outcome = await s.c
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag, expectedBytes: 3300000000);
    expect(outcome.ok, isTrue);
    expect(client.calls, [_tag]);
  });

  test('after a pull the models are read again', () async {
    final s = setup(client: FakeOllamaPullClient(answer: const PullDone()));
    await s.c.read(
      ollamaAvailableModelsProvider('http://127.0.0.1:11434').future,
    );
    final before = s.reads[0];
    await s.c.read(modelDownloadsProvider.notifier).pullOllama(_tag);
    await s.c.read(
      ollamaAvailableModelsProvider('http://127.0.0.1:11434').future,
    );
    expect(s.reads[0], greaterThan(before));
  });

  test('nothing leaves the slot taken', () async {
    final broken = setup(client: _BrokenPullClient()).c;
    final outcome = await broken
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag);
    expect(outcome.ok, isFalse);
    expect(broken.read(modelDownloadsProvider).busy, isFalse);
    expect(broken.read(modelDownloadsProvider).failures, contains(_key));

    // Ollama breaks when asked what the model reads: it is downloaded, and
    // read as text only.
    final c = setup(
      client: FakeOllamaPullClient(answer: const PullDone()),
      show: (_) => throw StateError('rotto'),
    ).c;
    final shown = await c
        .read(modelDownloadsProvider.notifier)
        .pullOllama(_tag, forImages: true, useForImages: true);
    expect(shown.ok, isTrue);
    expect(shown.seesImages, isFalse);
    expect(c.read(modelDownloadsProvider).busy, isFalse);
    expect(c.read(extendedSettingsProvider).ollamaVisionModel, '');
  });

  test('the slot outlives the tab', () async {
    expect(
      modelDownloadsProvider,
      isA<NotifierProvider<ModelDownloads, ModelDownloadsState>>(),
    );
    final client = FakeOllamaPullClient(answer: null);
    final c = setup(client: client).c;
    unawaited(c.read(modelDownloadsProvider.notifier).pullOllama(_tag));
    // Nobody listens: an autoDispose provider would have let go by now.
    await _settle();
    await _settle();
    expect(c.read(modelDownloadsProvider).running?.label, _tag);
    client.pulls.single.finish(const PullDone());
    await _settle();
    expect(c.read(modelDownloadsProvider).busy, isFalse);
  });

  group('OllamaJobs', () {
    test(
      'a chat model pull checks the disk with the size it was given',
      () async {
        final client = FakeOllamaPullClient(answer: const PullDone());
        final c = setup(client: client, diskFree: 4 * gib).c;
        final jobs = c.read(ollamaJobsProvider.notifier);
        expect(
          await jobs.download(
            'qwen3:32b',
            activate: false,
            expectedBytes: 20201253829,
          ),
          isFalse,
        );
        expect(client.calls, isEmpty);
        expect(
          c.read(ollamaJobsProvider).log,
          "Scaricamento di qwen3:32b non riuscito: Non c'è spazio: servono 19 "
          'GB, sul disco ne restano 4,0.',
        );
      },
    );

    test('a name with no known size still needs the 2 GB margin', () async {
      final client = FakeOllamaPullClient(answer: const PullDone());
      final c = setup(client: client, diskFree: gib).c;
      expect(
        await c
            .read(ollamaJobsProvider.notifier)
            .download('mistral:7b', activate: false),
        isFalse,
      );
      expect(client.calls, isEmpty);
      expect(
        c.read(ollamaJobsProvider).log,
        "Scaricamento di mistral:7b non riuscito: Non c'è spazio: sul disco "
        'restano 1,0 GB, meno dei 2 di margine.',
      );
    });

    test('OllamaJobs.download goes through the same slot', () async {
      final client = FakeOllamaPullClient(answer: null);
      final c = setup(client: client).c;
      final first = c.read(modelDownloadsProvider.notifier).pullOllama(_tag);
      await _settle();

      final jobs = c.read(ollamaJobsProvider.notifier);
      expect(await jobs.download('qwen3:32b', activate: false), isFalse);
      expect(
        c.read(ollamaJobsProvider).log,
        'Un altro scaricamento è in corso: qwen3-vl:4b.',
      );
      // The refusal is the download's word: said under the shop.
      expect(c.read(ollamaJobsProvider).lastJob, OllamaJob.download);
      expect(c.read(ollamaJobsProvider).isDownloading, isFalse);
      expect(client.calls, [_tag]);

      client.pulls.single.finish(const PullDone());
      await first;

      final second = jobs.download('qwen3:32b', activate: false);
      await _settle();
      expect(c.read(ollamaJobsProvider).downloadingModel, 'qwen3:32b');
      expect(c.read(modelDownloadsProvider).running?.label, 'qwen3:32b');
      expect(client.calls, [_tag, 'qwen3:32b']);
      client.pulls.last.finish(const PullDone());
      expect(await second, isTrue);
      expect(c.read(ollamaJobsProvider).log, 'Scaricato qwen3:32b.');
      expect(c.read(ollamaJobsProvider).lastJob, OllamaJob.download);
      expect(c.read(ollamaJobsProvider).isDownloading, isFalse);
      expect(c.read(ollamaJobsProvider).failedDownload, isNull);
    });

    // «Modelli di Ollama» shows the log of a download, «Installazione di
    // Ollama» the log of an install: each job says which it was, and a note
    // of the tab is neither.
    test('lastJob: a download, an install, a note', () async {
      final s = setup(client: FakeOllamaPullClient(answer: const PullDone()));
      final c = s.c;
      final jobs = c.read(ollamaJobsProvider.notifier);
      expect(c.read(ollamaJobsProvider).lastJob, isNull);

      expect(await jobs.download('qwen3:32b', activate: false), isTrue);
      expect(c.read(ollamaJobsProvider).lastJob, OllamaJob.download);

      final installing = jobs.install(LocalAiInstallMethod.script);
      await _settle();
      expect(c.read(ollamaJobsProvider).lastJob, OllamaJob.install);
      s.installer.done.complete(
        const LocalAiCommandResult(exitCode: 0, output: 'installato'),
      );
      await installing;
      expect(c.read(ollamaJobsProvider).lastJob, OllamaJob.install);
      expect(c.read(ollamaJobsProvider).log, 'installato');

      jobs.setLog('Serve il nome del modello.');
      expect(c.read(ollamaJobsProvider).lastJob, isNull);
    });

    test('a failed or cancelled download says so in the log', () async {
      final failing = setup(
        client: FakeOllamaPullClient(
          answer: const PullFailed('Ollama non risponde su 127.0.0.1:11434'),
        ),
      ).c;
      expect(
        await failing
            .read(ollamaJobsProvider.notifier)
            .download('qwen3:32b', activate: false),
        isFalse,
      );
      expect(
        failing.read(ollamaJobsProvider).log,
        'Scaricamento di qwen3:32b non riuscito: Ollama non risponde su '
        '127.0.0.1:11434',
      );
      expect(failing.read(ollamaJobsProvider).failedDownload, 'qwen3:32b');

      final client = FakeOllamaPullClient(answer: null);
      final cancelling = setup(client: client).c;
      final pending = cancelling
          .read(ollamaJobsProvider.notifier)
          .download('qwen3:32b', activate: false);
      await _settle();
      cancelling.read(modelDownloadsProvider.notifier).cancel();
      expect(await pending, isFalse);
      expect(
        cancelling.read(ollamaJobsProvider).log,
        'Scaricamento di qwen3:32b annullato.',
      );
      expect(cancelling.read(ollamaJobsProvider).failedDownload, isNull);
    });

    test('the activation waits for the end, and needs Ollama to serve '
        'then', () async {
      for (final (preset, expected) in [
        ('ollama', 'mistral:7b'),
        ('ds4', 'qwen3:32b'),
      ]) {
        final c = setup(
          client: FakeOllamaPullClient(answer: const PullDone()),
          settings: ExtendedAppSettings(
            aiBackendPreset: preset,
            ollamaModelName: 'qwen3:32b',
          ),
        ).c;
        expect(
          await c
              .read(ollamaJobsProvider.notifier)
              .download('mistral:7b', activate: true),
          isTrue,
        );
        expect(
          c.read(extendedSettingsProvider).ollamaModelName,
          expected,
          reason: preset,
        );
      }
    });

    test('an Ollama install and a pull refuse each other', () async {
      final client = FakeOllamaPullClient(answer: null);
      final s = setup(client: client);
      final c = s.c;

      // An install while a pull runs: refused, and it says why.
      final pending = c.read(modelDownloadsProvider.notifier).pullOllama(_tag);
      await _settle();
      await c
          .read(ollamaJobsProvider.notifier)
          .install(LocalAiInstallMethod.script);
      expect(s.installer.runs, isEmpty);
      expect(c.read(ollamaJobsProvider).installing, isFalse);
      expect(
        c.read(ollamaJobsProvider).log,
        'Un altro scaricamento è in corso: qwen3-vl:4b.',
      );
      client.pulls.single.finish(const PullDone());
      await pending;

      // A pull while Ollama installs (and restarts): refused, Ollama is
      // not asked.
      final installing = c
          .read(ollamaJobsProvider.notifier)
          .install(LocalAiInstallMethod.script);
      await _settle();
      expect(c.read(ollamaJobsProvider).installing, isTrue);
      final refused = await c
          .read(modelDownloadsProvider.notifier)
          .pullOllama('gemma4:12b');
      expect(refused.ok, isFalse);
      expect(refused.reason, startsWith('Un altro scaricamento è in corso'));
      expect(client.calls, [_tag]);
      expect(c.read(modelDownloadsProvider).busy, isFalse);

      s.installer.done.complete(
        const LocalAiCommandResult(exitCode: 0, output: 'installato'),
      );
      await installing;
      expect(c.read(ollamaJobsProvider).installing, isFalse);
    });
  });

  group('recipes', () {
    const root = '/fake/comfyui';
    final zImage = catalogEntryById('z-image-turbo')!;
    final klein = catalogEntryById('flux2-klein-4b')!;
    const zKey = 'recipe:z-image-turbo';
    // Z-Image Turbo's files but its VAE, which this machine already has.
    final zMissing = [
      for (final f in zImage.files)
        if (f.folder != 'vae') f,
    ];

    ModelFile small(String name, int bytes) => ModelFile(
      folder: 'vae',
      path: name,
      repo: 'Comfy-Org/x',
      revision: 'a' * 40,
      repoPath: name,
      bytes: bytes,
      sha256: '0' * 64,
    );
    final twoFiles = ModelCatalogEntry(
      id: 'two-files',
      title: 'Due file',
      job: ImageJob.makeImages,
      runtime: ModelRuntime.comfyui,
      tier: ModelTier.light,
      purpose: ModelPurpose.textToImage,
      files: [small('a.safetensors', 100), small('b.safetensors', 200)],
      downloadBytes: 300,
      weightsBytes: 300,
      peakVramBytes: gib,
      licence: const ModelLicence('MIT'),
      sources: const ['https://huggingface.co/Comfy-Org/x'],
      checkedOn: '2026-11-20',
    );

    test('a recipe fetch aggregates progress over its missing files', () async {
      final clock = _Clock();
      final hf = FakeHfFileDownloader(hold: true);
      final c = setup(client: FakeOllamaPullClient(), clock: clock, hf: hf).c;
      final start = clock.now;
      final pending = c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(twoFiles, missing: twoFiles.files, root: root);
      await _settle();

      var job = c.read(modelDownloadsProvider).running!;
      expect(job.key, 'recipe:two-files');
      expect(job.kind, DownloadKind.files);
      expect(job.label, 'Due file');
      expect(job.startedAt, start);
      expect(job.doneBytes, 0);
      expect(job.totalBytes, 300);
      // One file after another.
      expect(hf.fileNames, ['a.safetensors']);

      hf.fetches[0].onProgress!(100, 100);
      hf.fetches[0].done.complete(HfFetchResult.downloaded);
      await _settle();
      expect(hf.fileNames, ['a.safetensors', 'b.safetensors']);
      clock.now = clock.now.add(const Duration(milliseconds: 300));
      hf.fetches[1].onProgress!(50, 200);
      await _settle();

      job = c.read(modelDownloadsProvider).running!;
      expect(job.doneBytes, 150);
      expect(job.totalBytes, 300);

      hf.fetches[1].done.complete(HfFetchResult.downloaded);
      final outcome = await pending;
      expect(outcome.ok, isTrue);
      expect(c.read(modelDownloadsProvider).busy, isFalse);
      expect([for (final f in hf.fetches) f.root], [root, root]);
    });

    test('bytes already on the disk are not paced as new', () async {
      final clock = _Clock();
      final hf = FakeHfFileDownloader(hold: true);
      final c = setup(client: FakeOllamaPullClient(), clock: clock, hf: hf).c;
      final pending = c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(twoFiles, missing: twoFiles.files, root: root);
      await _settle();

      // The first file was already whole: all of it was there.
      hf.fetches[0].onProgress!(100, 100);
      hf.fetches[0].done.complete(HfFetchResult.alreadyThere);
      await _settle();
      // A minute of hashing later, the second resumes at 50 of 200.
      clock.now = clock.now.add(const Duration(seconds: 60));
      hf.fetches[1].onProgress!(50, 200);
      await _settle();
      var job = c.read(modelDownloadsProvider).running!;
      expect(job.baseBytes, 150);
      expect(job.movingSince, isNull);

      final atBase = clock.now;
      clock.now = clock.now.add(const Duration(milliseconds: 300));
      hf.fetches[1].onProgress!(80, 200);
      await _settle();
      job = c.read(modelDownloadsProvider).running!;
      expect(job.doneBytes, 180);
      expect(job.baseBytes, 150);
      // Paced from when the second file stood at its base, not from the
      // minute the first one took.
      expect(job.movingSince, atBase);

      hf.fetches[1].done.complete(HfFetchResult.downloaded);
      expect((await pending).ok, isTrue);
    });

    test('a shared file already on disk is not fetched', () async {
      final hf = FakeHfFileDownloader();
      final c = setup(client: FakeOllamaPullClient(), hf: hf).c;
      final downloads = c.read(modelDownloadsProvider.notifier);

      final outcome = await downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      expect(outcome.ok, isTrue);
      expect(hf.fileNames, [
        'z_image_turbo_bf16.safetensors',
        'qwen_3_4b.safetensors',
      ]);

      // Two recipes' missing files, the shared encoder in both: once.
      hf.fetches.clear();
      await downloads.fetchRecipe(
        klein,
        missing: [...klein.files, ...zMissing],
        root: root,
      );
      expect(hf.fileNames, [
        'flux-2-klein-4b.safetensors',
        'qwen_3_4b.safetensors',
        'flux2-vae.safetensors',
        'z_image_turbo_bf16.safetensors',
      ]);
    });

    test('an interruption stays on the row and promises resume', () async {
      final hf = FakeHfFileDownloader(
        answer: (f) => f.fileName == 'qwen_3_4b.safetensors'
            ? const HfDownloadFailure(
                HfFailureKind.network,
                'huggingface.co non raggiungibile',
              )
            : null,
      );
      final c = setup(client: FakeOllamaPullClient(), hf: hf).c;
      final outcome = await c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(zImage, missing: zMissing, root: root);

      expect(outcome.ok, isFalse);
      final state = c.read(modelDownloadsProvider);
      expect(
        state.failures[zKey],
        'Scaricamento interrotto: huggingface.co non raggiungibile. Riprova '
        'riparte da dove si era fermato.',
      );
      expect(state.resumable, contains(zKey));
      expect(state.busy, isFalse);
      expect(hf.fileNames, [
        'z_image_turbo_bf16.safetensors',
        'qwen_3_4b.safetensors',
      ]);
    });

    test('a hash mismatch says so plainly', () async {
      final hf = FakeHfFileDownloader(
        answer: (_) => const HfDownloadFailure(
          HfFailureKind.hashMismatch,
          "Il file non corrisponde (SHA-256 diverso): l'ho cancellato.",
        ),
      );
      final c = setup(client: FakeOllamaPullClient(), hf: hf).c;
      await c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(zImage, missing: zMissing, root: root);

      final state = c.read(modelDownloadsProvider);
      expect(
        state.failures[zKey],
        "Il file non corrisponde (SHA-256 diverso): l'ho cancellato.",
      );
      expect(state.resumable, isNot(contains(zKey)));
      // The first failure stops the recipe.
      expect(hf.fileNames, ['z_image_turbo_bf16.safetensors']);
    });

    test('a recipe waits for an Ollama pull, and the other way '
        'round', () async {
      final client = FakeOllamaPullClient(answer: null);
      final hf = FakeHfFileDownloader(hold: true);
      final c = setup(client: client, hf: hf).c;
      final downloads = c.read(modelDownloadsProvider.notifier);

      final pull = downloads.pullOllama(_tag);
      await _settle();
      final refused = await downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      expect(refused.ok, isFalse);
      expect(refused.reason, 'Un altro scaricamento è in corso: qwen3-vl:4b');
      expect(hf.fetches, isEmpty);
      expect(c.read(modelDownloadsProvider).failures, isEmpty);
      client.pulls.single.finish(const PullDone());
      await pull;

      final recipe = downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      await _settle();
      final second = await downloads.pullOllama(_tag);
      expect(second.reason, 'Un altro scaricamento è in corso: Z-Image Turbo');
      expect(client.calls, [_tag]);
      hf.fetches[0].done.complete(HfFetchResult.downloaded);
      await _settle();
      hf.fetches[1].done.complete(HfFetchResult.alreadyThere);
      expect((await recipe).ok, isTrue);
    });

    test('a failed or cancelled fetch reads the folder and its disk '
        'again', () async {
      for (final failure in const [
        HfDownloadFailure(HfFailureKind.network, 'huggingface.co giù'),
        HfDownloadFailure(HfFailureKind.cancelled, 'Scaricamento annullato'),
      ]) {
        var indexReads = 0;
        var diskReads = 0;
        final c = setup(
          client: FakeOllamaPullClient(),
          hf: FakeHfFileDownloader(answer: (_) => failure),
          extra: [
            modelFolderIndexProvider.overrideWith((ref) async {
              indexReads++;
              return const ModelFolderIndex(rootExists: true);
            }),
            diskFreeProvider.overrideWith((ref, path) async {
              diskReads++;
              return 1870 * gib;
            }),
          ],
        ).c;
        final index = c.listen(modelFolderIndexProvider, (_, _) {});
        final disk = c.listen(diskFreeProvider(root), (_, _) {});
        addTearDown(index.close);
        addTearDown(disk.close);
        await c.read(modelFolderIndexProvider.future);
        await c.read(diskFreeProvider(root).future);

        await c
            .read(modelDownloadsProvider.notifier)
            .fetchRecipe(zImage, missing: zMissing, root: root);
        await c.read(modelFolderIndexProvider.future);
        await c.read(diskFreeProvider(root).future);
        // The row's files, «Riprova» and its disk line read the disk now.
        expect(indexReads, 2, reason: failure.kind.name);
        expect(diskReads, 2, reason: failure.kind.name);
      }
    });

    test('a resume needs room only for the bytes still to come', () async {
      final encoder = zImage.files.singleWhere(
        (f) => f.folder == 'text_encoders',
      );
      // 7 GB free, and the encoder's .part already holds 4,5 of its 7,5.
      final hf = FakeHfFileDownloader(partials: {encoder.sha256: 4831838208});
      final s = setup(
        client: FakeOllamaPullClient(),
        diskFree: 7 * gib,
        hf: hf,
      );
      final outcome = await s.c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(zImage, missing: [encoder], root: root);
      expect(outcome.ok, isTrue);
      expect(hf.fileNames, ['qwen_3_4b.safetensors']);

      // With 4 GB free the 3,0 still to come and the margin do not fit.
      final small = setup(
        client: FakeOllamaPullClient(),
        diskFree: 4 * gib,
        hf: FakeHfFileDownloader(partials: {encoder.sha256: 4831838208}),
      );
      final refused = await small.c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(zImage, missing: [encoder], root: root);
      expect(
        refused.reason,
        "Non c'è spazio: servono 3,0 GB più 2 di margine, sul disco ne "
        'restano 4,0.',
      );
    });

    test('no room on the disk: nothing is asked', () async {
      final hf = FakeHfFileDownloader();
      final s = setup(client: FakeOllamaPullClient(), diskFree: gib, hf: hf);
      final outcome = await s.c
          .read(modelDownloadsProvider.notifier)
          .fetchRecipe(zImage, missing: zMissing, root: root);

      const noRoom = "Non c'è spazio: servono 19 GB, sul disco ne restano 1,0.";
      expect(outcome.ok, isFalse);
      expect(outcome.reason, noRoom);
      expect(s.c.read(modelDownloadsProvider).failures[zKey], noRoom);
      expect(s.c.read(modelDownloadsProvider).busy, isFalse);
      expect(hf.fetches, isEmpty);
      // The models folder's own disk is the one that counts.
      expect(s.probe.asked, [root]);
    });

    test('Annulla leaves no failure, and keeps the resume', () async {
      final held = FakeHfFileDownloader(hold: true);
      final c = setup(client: FakeOllamaPullClient(), hf: held).c;
      final downloads = c.read(modelDownloadsProvider.notifier);
      final first = downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      await _settle();
      held.fetches.single.done.completeError(
        const HfDownloadFailure(
          HfFailureKind.http,
          'Hugging Face ha risposto 503',
        ),
      );
      await first;
      expect(c.read(modelDownloadsProvider).resumable, contains(zKey));

      // «Riprova», then «Annulla»: the .part stays for the next try.
      final again = downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      await _settle();
      expect(c.read(modelDownloadsProvider).failures, isEmpty);
      downloads.cancel();
      expect(held.fetches.last.cancel!.cancelled, isTrue);
      held.fetches.last.done.completeError(
        const HfDownloadFailure(
          HfFailureKind.cancelled,
          'Scaricamento annullato',
        ),
      );
      final outcome = await again;
      expect(outcome.cancelled, isTrue);
      final state = c.read(modelDownloadsProvider);
      expect(state.failures, isEmpty);
      expect(state.resumable, contains(zKey));
      expect(state.busy, isFalse);
    });

    test('a success clears the failure and the resume, and reads the disk '
        'again', () async {
      var fail = true;
      final hf = FakeHfFileDownloader(
        answer: (_) => fail
            ? const HfDownloadFailure(
                HfFailureKind.network,
                'huggingface.co non raggiungibile',
              )
            : null,
      );
      final s = setup(client: FakeOllamaPullClient(), hf: hf);
      final c = s.c;
      final downloads = c.read(modelDownloadsProvider.notifier);
      await downloads.fetchRecipe(zImage, missing: zMissing, root: root);
      expect(c.read(modelDownloadsProvider).failures, contains(zKey));

      final sub = c.listen(diskFreeProvider(root), (_, _) {});
      addTearDown(sub.close);
      await c.read(diskFreeProvider(root).future);
      final asked = s.probe.asked.length;

      fail = false;
      final outcome = await downloads.fetchRecipe(
        zImage,
        missing: zMissing,
        root: root,
      );
      expect(outcome.ok, isTrue);
      final state = c.read(modelDownloadsProvider);
      expect(state.failures, isNot(contains(zKey)));
      expect(state.resumable, isNot(contains(zKey)));
      await _settle();
      // Its own check, then the free space read again.
      expect(s.probe.asked.length, asked + 2);
    });

    test('a success reads the models folder and the loaders again', () async {
      const endpoint = 'http://127.0.0.1:8188';
      var indexReads = 0;
      var loaderReads = 0;
      var fail = true;
      final c = setup(
        client: FakeOllamaPullClient(),
        hf: FakeHfFileDownloader(
          answer: (_) => fail
              ? const HfDownloadFailure(
                  HfFailureKind.network,
                  'huggingface.co non raggiungibile',
                )
              : null,
        ),
        extra: [
          modelFolderIndexProvider.overrideWith((ref) async {
            indexReads++;
            return thisMachineIndex;
          }),
          comfyLoadersProvider.overrideWith((ref, endpoint) async {
            loaderReads++;
            return null;
          }),
        ],
      ).c;
      final index = c.listen(modelFolderIndexProvider, (_, _) {});
      final loaders = c.listen(comfyLoadersProvider(endpoint), (_, _) {});
      addTearDown(index.close);
      addTearDown(loaders.close);
      await c.read(modelFolderIndexProvider.future);
      await c.read(comfyLoadersProvider(endpoint).future);
      expect((indexReads, loaderReads), (1, 1));

      final downloads = c.read(modelDownloadsProvider.notifier);
      await downloads.fetchRecipe(zImage, missing: zMissing, root: root);
      await _settle();
      // A failure may follow a file that did arrive, and a .part grew: the
      // folder is read again. ComfyUI's loaders only after a success.
      expect((indexReads, loaderReads), (2, 1));

      fail = false;
      await downloads.fetchRecipe(zImage, missing: zMissing, root: root);
      await _settle();
      expect((indexReads, loaderReads), (3, 2));
    });
  });

  group('pinned downloads', () {
    const root = '/models';
    const requests = [
      PinRequest(
        folder: 'upscale_models',
        destPath: 'x2.safetensors',
        repo: 'o/up',
        revision: 'main',
        repoPath: 'weights/x2.safetensors',
      ),
      PinRequest(
        folder: 'controlnet',
        destPath: 'sub/c.safetensors',
        repo: 'o/cn',
        revision: 'main',
        repoPath: 'c.safetensors',
      ),
    ];

    test('pins every file, then fetches them with the pinned facts', () async {
      final hub = FakeHfHubClient(
        answer: (repo, rev, path) => HfPinned(
          '$repo-moved',
          'b' * 40,
          HfFileInfo(path: path, bytes: path.length * 10, sha256: 'c' * 64),
        ),
      );
      final hf = FakeHfFileDownloader();
      final c = setup(
        client: FakeOllamaPullClient(),
        hf: hf,
        extra: [hfHubClientProvider.overrideWithValue(hub)],
      ).c;
      final outcome = await c
          .read(modelDownloadsProvider.notifier)
          .fetchPinned('files:up', 'Due', requests, root: root);
      expect(outcome.ok, isTrue);
      expect(hub.pinned, [
        ('o/up', 'main', 'weights/x2.safetensors'),
        ('o/cn', 'main', 'c.safetensors'),
      ]);
      expect(hf.fetches.map((f) => f.file.folder), [
        'upscale_models',
        'controlnet',
      ]);
      expect(hf.fetches.map((f) => f.file.path), [
        'x2.safetensors',
        'sub/c.safetensors',
      ]);
      final first = hf.fetches.first.file;
      expect(first.repo, 'o/up-moved');
      expect(first.revision, 'b' * 40);
      expect(first.sha256, 'c' * 64);
      expect(first.repoPath, 'weights/x2.safetensors');
      expect(first.bytes, 'weights/x2.safetensors'.length * 10);
      expect(c.read(modelDownloadsProvider).busy, isFalse);
    });

    test('a refused pin ends with its reason and downloads nothing', () async {
      final hub = FakeHfHubClient(
        answer: (_, _, _) => const HfPinRefused(
          'Serve un account Hugging Face: la app non ne usa',
        ),
      );
      final hf = FakeHfFileDownloader();
      final c = setup(
        client: FakeOllamaPullClient(),
        hf: hf,
        extra: [hfHubClientProvider.overrideWithValue(hub)],
      ).c;
      final outcome = await c
          .read(modelDownloadsProvider.notifier)
          .fetchPinned('files:up', 'Due', requests, root: root);
      expect(outcome.ok, isFalse);
      const why = 'Serve un account Hugging Face: la app non ne usa';
      expect(outcome.reason, why);
      expect(c.read(modelDownloadsProvider).failures['files:up'], why);
      expect(hf.fetches, isEmpty);
      expect(hub.pinned, hasLength(1));
      expect(c.read(modelDownloadsProvider).busy, isFalse);
    });

    test('Annulla while pinning ends clean: no failure, no more pins, '
        'no fetch', () async {
      final hub = FakeHfHubClient(
        answer: (_, _, _) => const HfPinRefused('Serve un account'),
      )..hold = Completer<void>();
      final hf = FakeHfFileDownloader();
      final c = setup(
        client: FakeOllamaPullClient(),
        hf: hf,
        extra: [hfHubClientProvider.overrideWithValue(hub)],
      ).c;
      final downloads = c.read(modelDownloadsProvider.notifier);
      final pending = downloads.fetchPinned(
        'files:up',
        'Due',
        requests,
        root: root,
      );
      await _settle();
      downloads.cancel();
      hub.hold!.complete();
      final outcome = await pending;
      expect(outcome.cancelled, isTrue);
      expect(outcome.ok, isFalse);
      expect(c.read(modelDownloadsProvider).failures, isEmpty);
      expect(hub.pinned, hasLength(1));
      expect(hf.fetches, isEmpty);
      expect(c.read(modelDownloadsProvider).busy, isFalse);
    });

    test('a request that could never land is refused before any pin', () async {
      for (final list in [
        [
          const PinRequest(
            folder: 'controlnet',
            destPath: 'x.safetensors',
            repo: 'o/a',
            revision: 'main',
            repoPath: 'x.bin',
          ),
        ],
        [
          requests.first,
          const PinRequest(
            folder: 'custom_nodes',
            destPath: 'x.safetensors',
            repo: 'o/a',
            revision: 'main',
            repoPath: 'x.safetensors',
          ),
        ],
        [
          const PinRequest(
            folder: 'unet',
            destPath: '../x.safetensors',
            repo: 'o/a',
            revision: 'main',
            repoPath: 'x.safetensors',
          ),
        ],
      ]) {
        final hub = FakeHfHubClient();
        final hf = FakeHfFileDownloader();
        final c = setup(
          client: FakeOllamaPullClient(),
          hf: hf,
          extra: [hfHubClientProvider.overrideWithValue(hub)],
        ).c;
        final outcome = await c
            .read(modelDownloadsProvider.notifier)
            .fetchPinned('files:up', 'Due', list, root: root);
        expect(outcome.ok, isFalse);
        expect(outcome.reason, isNotNull);
        expect(
          c.read(modelDownloadsProvider).failures['files:up'],
          outcome.reason,
        );
        expect(hub.pinned, isEmpty);
        expect(hf.fetches, isEmpty);
        expect(c.read(modelDownloadsProvider).busy, isFalse);
      }
      final c = setup(client: FakeOllamaPullClient()).c;
      final bin = await c
          .read(modelDownloadsProvider.notifier)
          .fetchPinned('files:b', 'B', const [
            PinRequest(
              folder: 'vae',
              destPath: 'x.safetensors',
              repo: 'o/a',
              revision: 'main',
              repoPath: 'x.bin',
            ),
          ], root: root);
      expect(bin.reason, 'Scarico solo file .safetensors o .gguf, non x.bin');

      // Review files-nul-name: a control character in a name or a folder is
      // refused before any pin, whatever its extension looks like.
      for (final request in const [
        PinRequest(
          folder: 'checkpoints',
          destPath: 'sd15_fast.ckpt\u0000.safetensors',
          repo: 'o/a',
          revision: 'main',
          repoPath: 'model.safetensors',
        ),
        PinRequest(
          folder: 'checkpoints',
          destPath: 'sub/line\nbreak.safetensors',
          repo: 'o/a',
          revision: 'main',
          repoPath: 'model.safetensors',
        ),
        PinRequest(
          folder: 'checkpoints',
          destPath: 'x.safetensors',
          repo: 'o/a',
          revision: 'main',
          repoPath: 'dir\u007f/model.safetensors',
        ),
      ]) {
        final hub = FakeHfHubClient();
        final c = setup(
          client: FakeOllamaPullClient(),
          extra: [hfHubClientProvider.overrideWithValue(hub)],
        ).c;
        final outcome = await c
            .read(modelDownloadsProvider.notifier)
            .fetchPinned('files:c', 'C', [request], root: root);
        expect(outcome.ok, isFalse, reason: request.destPath);
        expect(
          outcome.reason,
          'Il nome del file ha un carattere di controllo: non lo scarico',
          reason: request.destPath,
        );
        expect(hub.pinned, isEmpty);
      }
    });

    test('the slot is taken while pinning, and a second one is refused '
        'before any pin', () async {
      final hub = FakeHfHubClient()..hold = Completer<void>();
      final other = FakeHfHubClient();
      final c = setup(
        client: FakeOllamaPullClient(),
        extra: [hfHubClientProvider.overrideWithValue(hub)],
      ).c;
      final downloads = c.read(modelDownloadsProvider.notifier);
      final first = downloads.fetchPinned(
        'files:up',
        'Due',
        requests,
        root: root,
      );
      await _settle();
      final job = c.read(modelDownloadsProvider).running!;
      expect(job.status, 'Fisso le revisioni su Hugging Face…');
      final second = await downloads.fetchPinned(
        'files:other',
        'Altro',
        requests,
        root: root,
      );
      expect(second.ok, isFalse);
      expect(second.reason, 'Un altro scaricamento è in corso: Due');
      expect(hub.pinned, hasLength(1));
      expect(other.pinned, isEmpty);
      hub.hold!.complete();
      expect((await first).ok, isTrue);
    });
  });
}
