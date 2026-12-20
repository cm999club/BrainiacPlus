import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/image_engine/hf_hub.dart';
import '../../../core/image_engine/io/hf_transport.dart';
import '../../../core/model_catalog/figures.dart';
import '../../../core/model_catalog/fit.dart';
import '../../../core/model_catalog/io/hf_file_download.dart';
import '../../../core/model_catalog/model_catalog_entry.dart';
import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/engine_vision.dart';
import '../../../core/services/ollama_pull.dart';
import 'extended_settings_provider.dart';
import 'image_models_providers.dart';
import 'machine_providers.dart';
import 'ollama_inventory_provider.dart';
import 'ollama_jobs_provider.dart';

// One download at a time for the whole app (spec 2026-11-20-images-settings,
// «Scaricamenti»): gigabytes each, and two at once would share the disk and
// the line for nothing. The slot outlives the tab that started it.

/// Pulls through the local Ollama's `/api/pull`. Overridable: no test
/// reaches a daemon.
final ollamaPullClientProvider = Provider<OllamaPullClient>(
  (ref) => OllamaPullClient(),
);

/// Fetches recipe files from Hugging Face. Overridable: no test reaches
/// the network.
final hfFileDownloaderProvider = Provider<HfFileDownloader>(
  (ref) => HfFileDownloader(),
);

/// Hugging Face's hub, asked at the click on «Scarica» to pin a file to a
/// commit with its size and SHA-256. Overridable: no test reaches the
/// network.
final hfHubClientProvider = Provider<HfHubClient>(
  (ref) => HfHubClient(get: hfGet, post: hfPostForm),
);

/// The clock of the downloads: their start, and the pace of their progress.
final downloadClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// What a download fetches: an Ollama model, or a recipe's files.
enum DownloadKind { ollama, files }

/// The download under way.
class DownloadJob {
  const DownloadJob({
    required this.key,
    required this.kind,
    required this.label,
    required this.startedAt,
    this.doneBytes = 0,
    this.totalBytes,
    this.status,
    this.baseBytes = 0,
    this.movingSince,
  });

  /// The row it belongs to («ollama:qwen3-vl:4b»).
  final String key;
  final DownloadKind kind;

  /// What the user sees it called: the Ollama tag, the recipe's title.
  final String label;
  final DateTime startedAt;
  final int doneBytes;

  /// Null until the source says.
  final int? totalBytes;

  /// The source's last words («pulling manifest»).
  final String? status;

  /// Of [doneBytes], what was on the disk before this job brought a byte:
  /// a resumed `.part`, a file already in place, what Ollama kept.
  final int baseBytes;

  /// When the first byte past [baseBytes] arrived; null before.
  final DateTime? movingSince;

  /// «2,1 di 5,8 GB · 36 % · circa 1 min», as of [now]: the time left
  /// paces only what this job brought, since it began to bring it.
  String progressLineAt(DateTime now) {
    final since = movingSince;
    return progressLine(
      done: doneBytes,
      total: totalBytes,
      elapsed: since == null ? Duration.zero : now.difference(since),
      base: baseBytes,
    );
  }

  DownloadJob _progressed(
    int done,
    int? total,
    String? status, {
    required int base,
    required DateTime? movingSince,
  }) => DownloadJob(
    key: key,
    kind: kind,
    label: label,
    startedAt: startedAt,
    doneBytes: done,
    totalBytes: total,
    status: status,
    baseBytes: base,
    movingSince: movingSince,
  );
}

/// One file to download whose commit, size and SHA-256 are not known yet:
/// [fetchPinned] asks Hugging Face for them at the click.
class PinRequest {
  const PinRequest({
    required this.folder,
    required this.destPath,
    required this.repo,
    required this.revision,
    required this.repoPath,
  });

  /// The models folder it lands in (one of `allowedModelFolders`).
  final String folder;

  /// Where it goes, relative to [folder].
  final String destPath;

  /// «owner/name» on huggingface.co.
  final String repo;

  /// A branch or a commit: pinned to a commit at the click.
  final String revision;

  /// Its path inside [repo].
  final String repoPath;
}

/// How a download ended, for whoever started it.
class DownloadOutcome {
  const DownloadOutcome({
    required this.ok,
    this.cancelled = false,
    this.reason,
    this.seesImages,
  });

  final bool ok;

  /// «Annulla»: not a failure.
  final bool cancelled;

  /// Why it did not happen, in Italian; null when it did.
  final String? reason;

  /// Whether Ollama declares the model reads images, when asked.
  final bool? seesImages;
}

/// The slot: the download under way, and what is left on each row.
class ModelDownloadsState {
  const ModelDownloadsState({
    this.running,
    this.failures = const {},
    this.notes = const {},
    this.resumable = const {},
    this.pulledPartly = const {},
  });

  final DownloadJob? running;

  /// Per row, why its last download failed; it stays until the row tries
  /// again.
  final Map<String, String> failures;

  /// Per row, what its last download is worth knowing («solo testo»).
  final Map<String, String> notes;

  /// The rows whose last failure can resume: their `.part` waits on the
  /// disk, and the row reads «Riprova». Only Hugging Face files resume.
  final Set<String> resumable;

  /// The Ollama rows whose last pull stopped midway (failed or cancelled):
  /// Ollama may keep what arrived, so the model's size is at most what it
  /// needs. Nothing here promises a resume.
  final Set<String> pulledPartly;

  bool get busy => running != null;
}

/// One download at a time for the whole app, through one slot.
///
/// Not autoDispose: a download outlives the tab that started it, as
/// [OllamaJobs] learnt. Reads [MachineProbe] and [OllamaAdmin] directly,
/// never an autoDispose provider's future, which nobody would keep alive.
class ModelDownloads extends Notifier<ModelDownloadsState> {
  AppLocalizations get _t => ref.read(appL10nProvider);

  static String ollamaKey(String tag) => 'ollama:$tag';

  static String recipeKey(String id) => 'recipe:$id';

  /// The row of a template's or a variant's files.
  static String filesKey(String id) => 'files:$id';

  /// The progress shows at most this often.
  static const progressEvery = Duration(milliseconds: 250);

  OllamaPull? _pull;
  HfCancel? _hfCancel;
  DateTime? _shownAt;
  bool _cancelAsked = false;

  /// The job's bytes that were on the disk before it brought any, the
  /// last moment it stood at them (its start, or a report at the base),
  /// and from then on when it began to bring new ones: kept on every
  /// report, not only on the ones [progressEvery] lets show.
  int _base = 0;
  DateTime? _atBaseSince;
  DateTime? _movingSince;

  @override
  ModelDownloadsState build() => const ModelDownloadsState();

  /// Pulls [tag] into the local Ollama, whatever the chat engine is.
  ///
  /// Refused, without asking Ollama, while another download runs or Ollama
  /// installs (an install restarts the daemon). With [expectedBytes] the
  /// disk of Ollama's store must hold them with 2 GiB to spare, or nothing
  /// starts. With [forImages] Ollama is asked afterwards whether the model
  /// reads images; with [useForImages] too, a model that does becomes the
  /// image reader, but only if no reader was picked meanwhile. Nothing is
  /// loaded into the GPU afterwards.
  Future<DownloadOutcome> pullOllama(
    String tag, {
    int? expectedBytes,
    bool forImages = false,
    bool useForImages = false,
  }) async {
    // The slot is taken before the first await, so two calls never both
    // pass this check.
    final refusal = _busyReason();
    if (refusal != null) return DownloadOutcome(ok: false, reason: refusal);
    final key = ollamaKey(tag);
    _cancelAsked = false;
    _shownAt = null;
    _base = 0;
    _atBaseSince = null;
    _movingSince = null;
    state = ModelDownloadsState(
      running: DownloadJob(
        key: key,
        kind: DownloadKind.ollama,
        label: tag,
        startedAt: ref.read(downloadClockProvider)(),
      ),
      // A new try of a row clears what its last one left there.
      failures: {...state.failures}..remove(key),
      notes: {...state.notes}..remove(key),
      resumable: state.resumable,
      pulledPartly: state.pulledPartly,
    );
    try {
      return await _pullInSlot(
        tag,
        key,
        expectedBytes: expectedBytes,
        forImages: forImages,
        useForImages: useForImages,
      );
    } catch (e) {
      // Whatever went wrong, the slot is never left taken.
      if (state.running?.key == key) {
        _end(failure: (key, _t.mdInterrupted('$e')));
      }
      return DownloadOutcome(ok: false, reason: '$e');
    }
  }

  /// [pullOllama] once the slot is taken; every way out frees it.
  Future<DownloadOutcome> _pullInSlot(
    String tag,
    String key, {
    required int? expectedBytes,
    required bool forImages,
    required bool useForImages,
  }) async {
    if (expectedBytes != null) {
      final probe = ref.read(machineProbeProvider);
      int? free;
      try {
        free = await probe.diskFreeBytes(probe.ollamaStorePath());
      } catch (_) {
        free = null;
      }
      final noRoom = diskVerdict(
        missingBytes: expectedBytes,
        freeBytes: free,
        upTo: state.pulledPartly.contains(key),
      );
      if (noRoom != null) {
        _end(failure: (key, noRoom));
        return DownloadOutcome(ok: false, reason: noRoom);
      }
    }
    if (_cancelAsked) {
      _end();
      return const DownloadOutcome(ok: false, cancelled: true);
    }

    final pull = ref.read(ollamaPullClientProvider).pull(tag);
    _pull = pull;
    final progress = pull.progress.listen((p) => _progress(key, p));
    final PullOutcome outcome;
    try {
      outcome = await pull.outcome;
    } finally {
      _pull = null;
      unawaited(progress.cancel());
    }

    // What reached the disk changed its room, whatever the end.
    ref.invalidate(diskFreeProvider);
    switch (outcome) {
      case PullCancelled():
        _end(partly: (key, true));
        return const DownloadOutcome(ok: false, cancelled: true);
      case PullFailed(:final reason):
        // Ollama keeps the layers it finished, but resuming is not
        // documented: the row promises nothing, and counts the whole size
        // as at most what it needs.
        _end(failure: (key, _t.mdInterrupted(reason)), partly: (key, true));
        return DownloadOutcome(ok: false, reason: reason);
      case PullDone():
        state = _with(partly: (key, false));
        ref.invalidate(ollamaInventoryProvider);
        ref.invalidate(ollamaAvailableModelsProvider);
        if (!forImages && !useForImages) {
          _end();
          return const DownloadOutcome(ok: true);
        }
        Object? shown;
        try {
          shown = await ref.read(ollamaAdminProvider).show(tag);
        } catch (_) {
          shown = null;
        }
        // Unknown counts as text only: nothing is guessed from the name.
        final vision = EngineVision.fromOllamaShow(shown);
        if (!vision.readsImages) {
          _end(note: (key, _t.mdTextOnly));
          return const DownloadOutcome(ok: true, seesImages: false);
        }
        if (useForImages) {
          // Read again now: a reader picked during the pull is kept.
          final settings = ref.read(extendedSettingsProvider);
          if (settings.ollamaVisionModel.trim().isEmpty) {
            await ref
                .read(extendedSettingsProvider.notifier)
                .setSettings(settings.copyWith(ollamaVisionModel: tag));
          }
        }
        _end();
        return const DownloadOutcome(ok: true, seesImages: true);
    }
  }

  /// Fetches the [missing] files of [recipe] from Hugging Face into [root],
  /// one after another, as one download of the slot.
  ///
  /// Refused, without a request, while another download runs or Ollama
  /// installs. A file two lists share (by `sharedKey`, else by its path)
  /// is fetched once. The disk of [root] must hold them all with 2 GiB to
  /// spare. An interruption that can resume stays on the row as «Riprova»
  /// (the `.part` waits); a file that is not the expected one says so
  /// plainly; «Annulla» leaves no failure. Nothing is loaded into the GPU
  /// afterwards.
  Future<DownloadOutcome> fetchRecipe(
    ModelCatalogEntry recipe, {
    required List<ModelFile> missing,
    required String root,
  }) => fetchFiles(recipeKey(recipe.id), recipe.title, missing, root: root);

  /// [fetchRecipe] for any row: fetches [files] into [root] as one download
  /// of the slot, under [key] on the screen as [label]. Refused, without a
  /// request, while another download runs or Ollama installs.
  Future<DownloadOutcome> fetchFiles(
    String key,
    String label,
    List<ModelFile> files, {
    required String root,
  }) async {
    // The slot is taken before the first await, as for a pull.
    final refusal = _busyReason();
    if (refusal != null) return DownloadOutcome(ok: false, reason: refusal);
    _startFiles(key, label, files);
    return _runFiles(key, files, root: root);
  }

  /// Pins every file of [files] to a commit, then fetches them through
  /// [fetchFiles]' way, holding the slot the whole time: the slot is taken
  /// before the first await and not freed between pinning and fetching. The
  /// first refused pin ends the download with its reason on the row.
  Future<DownloadOutcome> fetchPinned(
    String key,
    String label,
    List<PinRequest> files, {
    required String root,
  }) async {
    final refusal = _busyReason();
    if (refusal != null) return DownloadOutcome(ok: false, reason: refusal);
    // Every request is checked before the first pin: nothing is asked of
    // Hugging Face for a file that could never land.
    for (final f in files) {
      final why = _requestRefusal(f);
      if (why != null) {
        _end(failure: (key, why));
        return DownloadOutcome(ok: false, reason: why);
      }
    }
    _startFiles(key, label, const [], status: _t.mdPinning);
    try {
      final hub = ref.read(hfHubClientProvider);
      final pinned = <ModelFile>[];
      for (final f in files) {
        if (_cancelAsked) {
          _end();
          return const DownloadOutcome(ok: false, cancelled: true);
        }
        final pin = await hub.pin(f.repo, f.revision, f.repoPath);
        if (_cancelAsked) {
          _end();
          return const DownloadOutcome(ok: false, cancelled: true);
        }
        switch (pin) {
          case HfPinRefused(:final reason):
            _end(failure: (key, reason));
            return DownloadOutcome(ok: false, reason: reason);
          case HfPinned(:final repo, :final revision, :final file):
            final sha = file.sha256;
            if (sha == null) {
              final why = _t.mdNoSignature;
              _end(failure: (key, why));
              return DownloadOutcome(ok: false, reason: why);
            }
            pinned.add(
              ModelFile(
                folder: f.folder,
                path: f.destPath,
                repo: repo,
                revision: revision,
                repoPath: file.path,
                bytes: file.bytes,
                sha256: sha,
              ),
            );
        }
      }
      if (_cancelAsked) {
        _end();
        return const DownloadOutcome(ok: false, cancelled: true);
      }
      // Same key, same slot: no gap where another download could slip in.
      _startFiles(key, label, pinned, keepCancel: true);
      return await _runFiles(key, pinned, root: root);
    } catch (e) {
      if (state.running?.key == key) {
        if (_cancelAsked) {
          _end();
          return const DownloadOutcome(ok: false, cancelled: true);
        }
        _end(failure: (key, _t.mdInterrupted('$e')));
      }
      return DownloadOutcome(ok: false, reason: '$e');
    }
  }

  /// Why [r] can never be downloaded, in the words of
  /// `HfFileDownloader.unsafeDestination`; null when it can.
  String? _requestRefusal(PinRequest r) {
    // A control character first: dart:io cuts a path at a NUL, so nothing
    // after it (its extension among them) would be checked as written.
    if ([r.folder, r.destPath, r.repoPath].any(hasControlCharacter)) {
      return controlCharacterRefusal;
    }
    final name = r.destPath.split('/').last;
    final escapes = _t.mdPathEscapes(name);
    for (final part in [r.folder, r.destPath]) {
      if (part.isEmpty ||
          part.contains('\\') ||
          part.startsWith('/') ||
          part.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
        return escapes;
      }
    }
    if (!allowedModelFolders.contains(r.folder)) {
      return _t.mdNotModelFolder(r.folder);
    }
    for (final path in [r.destPath, r.repoPath]) {
      if (!allowedModelExtensions.any(path.endsWith)) {
        return _t.mdOnlyExtensions(path.split('/').last);
      }
    }
    return null;
  }

  /// Takes the slot for [key]: the job, with the size of [files] counted
  /// once for a file two lists share (by `sharedKey`, else by its path).
  void _startFiles(
    String key,
    String label,
    List<ModelFile> files, {
    String? status,
    bool keepCancel = false,
  }) {
    final total = _dedupe(files).fold<int>(0, (sum, f) => sum + f.bytes);
    if (!keepCancel) _cancelAsked = false;
    _shownAt = null;
    _base = 0;
    _atBaseSince = null;
    _movingSince = null;
    state = ModelDownloadsState(
      running: DownloadJob(
        key: key,
        kind: DownloadKind.files,
        label: label,
        startedAt: ref.read(downloadClockProvider)(),
        totalBytes: status == null ? total : null,
        status: status,
      ),
      failures: {...state.failures}..remove(key),
      notes: {...state.notes}..remove(key),
      // The resume stays until this try says otherwise.
      resumable: state.resumable,
      pulledPartly: state.pulledPartly,
    );
  }

  static List<ModelFile> _dedupe(List<ModelFile> files) {
    final seen = <String>{};
    return [
      for (final f in files)
        if (seen.add(f.sharedKey ?? '${f.folder}/${f.path}')) f,
    ];
  }

  Future<DownloadOutcome> _runFiles(
    String key,
    List<ModelFile> all, {
    required String root,
  }) async {
    final files = _dedupe(all);
    final total = files.fold<int>(0, (sum, f) => sum + f.bytes);
    try {
      return await _fetchInSlot(key, files, total: total, root: root);
    } catch (e) {
      // Whatever went wrong, the slot is never left taken.
      if (state.running?.key == key) {
        _end(failure: (key, _t.mdInterrupted('$e')));
      }
      return DownloadOutcome(ok: false, reason: '$e');
    } finally {
      _hfCancel = null;
    }
  }

  /// [fetchRecipe] once the slot is taken; every way out frees it.
  Future<DownloadOutcome> _fetchInSlot(
    String key,
    List<ModelFile> files, {
    required int total,
    required String root,
  }) async {
    final probe = ref.read(machineProbeProvider);
    int? free;
    try {
      free = await probe.diskFreeBytes(root);
    } catch (_) {
      free = null;
    }
    final downloader = ref.read(hfFileDownloaderProvider);
    // The bytes of a .part already take room: only what is left counts.
    final left = files.fold<int>(
      0,
      (sum, f) => sum + downloader.bytesToFetch(f, root: root),
    );
    final noRoom = diskVerdict(missingBytes: left, freeBytes: free);
    if (noRoom != null) {
      _end(failure: (key, noRoom));
      return DownloadOutcome(ok: false, reason: noRoom);
    }

    final cancel = HfCancel();
    _hfCancel = cancel;
    if (_cancelAsked) cancel.cancel();
    var before = 0;
    try {
      for (final file in files) {
        var first = true;
        await downloader.fetch(
          file,
          root: root,
          cancel: cancel,
          onProgress: (done, _) {
            // A file's first report is what it had on the disk already.
            if (first) {
              first = false;
              _base += done;
            }
            _show(key, before + done, total, null);
          },
        );
        before += file.bytes;
      }
    } on HfDownloadFailure catch (e) {
      if (e.kind == HfFailureKind.cancelled) {
        // The .part stays: a resume the row promised is still true.
        _end();
        return const DownloadOutcome(ok: false, cancelled: true);
      }
      final reason = e.resumable
          ? _t.mdInterruptedResume(e.message)
          : e.message;
      _end(failure: (key, reason), resume: (key, e.resumable));
      return DownloadOutcome(ok: false, reason: reason);
    } finally {
      // Whatever the end, files may have reached the folder and .parts
      // grown: the recipe's row, «Riprova» and its disk line read again.
      ref.invalidate(diskFreeProvider);
      ref.invalidate(modelFolderIndexProvider);
    }
    // What ComfyUI says now.
    ref.invalidate(comfyLoadersProvider);
    _end(resume: (key, false));
    return const DownloadOutcome(ok: true);
  }

  /// «Annulla»: stops the download under way; its row keeps no failure.
  void cancel() {
    if (state.running == null) return;
    _cancelAsked = true;
    _pull?.cancel();
    _hfCancel?.cancel();
  }

  /// Why the slot cannot take a download now; null when it can.
  String? _busyReason() {
    final running = state.running;
    if (running != null) {
      return _t.mdBusy(running.label);
    }
    if (ref.read(ollamaJobsProvider).installing) {
      return _t.mdBusy(_t.mdOllamaInstall);
    }
    return null;
  }

  void _progress(String key, PullProgress progress) {
    if (state.running?.key == key) _base = progress.baseBytes;
    _show(key, progress.doneBytes, progress.totalBytes, progress.status);
  }

  /// The job's progress, at most every [progressEvery] on the clock.
  void _show(String key, int done, int? total, String? status) {
    final job = state.running;
    if (job == null || job.key != key) return;
    final now = ref.read(downloadClockProvider)();
    if (_movingSince == null) {
      // The new bytes came after the last report that stood at the base
      // (a file's hash, a request, are not part of the pace).
      if (done > _base) {
        _movingSince = _atBaseSince ?? job.startedAt;
      } else {
        _atBaseSince = now;
      }
    }
    final shown = _shownAt;
    if (shown != null && now.difference(shown) < progressEvery) return;
    _shownAt = now;
    state = ModelDownloadsState(
      running: job._progressed(
        done,
        total,
        status,
        base: _base,
        movingSince: _movingSince,
      ),
      failures: state.failures,
      notes: state.notes,
      resumable: state.resumable,
      pulledPartly: state.pulledPartly,
    );
  }

  /// Frees the slot, leaving [failure] or [note] on their row; [resume]
  /// marks its row as resumable or not, [partly] as pulled partly or not.
  void _end({
    (String, String)? failure,
    (String, String)? note,
    (String, bool)? resume,
    (String, bool)? partly,
  }) {
    final kept = _with(resume: resume, partly: partly);
    state = ModelDownloadsState(
      failures: {
        ...state.failures,
        if (failure != null) failure.$1: failure.$2,
      },
      notes: {...state.notes, if (note != null) note.$1: note.$2},
      resumable: kept.resumable,
      pulledPartly: kept.pulledPartly,
    );
  }

  /// [state] with [resume] and [partly] marked on their rows.
  ModelDownloadsState _with({(String, bool)? resume, (String, bool)? partly}) {
    Set<String> mark(Set<String> set, (String, bool)? change) {
      if (change == null) return set;
      final (key, on) = change;
      return on ? {...set, key} : ({...set}..remove(key));
    }

    return ModelDownloadsState(
      running: state.running,
      failures: state.failures,
      notes: state.notes,
      resumable: mark(state.resumable, resume),
      pulledPartly: mark(state.pulledPartly, partly),
    );
  }
}

final modelDownloadsProvider =
    NotifierProvider<ModelDownloads, ModelDownloadsState>(ModelDownloads.new);
