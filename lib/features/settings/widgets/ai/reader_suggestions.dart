import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../core/services/engine_live.dart';
import '../../../../core/services/local_ai_installer.dart';
import '../../../../core/services/ollama_admin.dart';
import '../../../../core/services/ollama_service_control.dart' show OllamaUnit;
import '../../../../core/theme/app_icons.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/machine_providers.dart';
import '../../providers/model_downloads_provider.dart';
import '../../providers/ollama_inventory_provider.dart';
import '../../providers/ollama_jobs_provider.dart';
import '../../providers/ollama_service_providers.dart';
import '../../providers/reader_vram_provider.dart';
import '../../providers/reading_status_provider.dart';
import '../../services/reading_status.dart';
import '../settings_action.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import 'catalog_row.dart';
import 'gpu_block_note.dart';
import 'model_params/param_controls.dart';
import 'model_rating_colors.dart' show inUseLabelColor;
import 'ollama_off_note.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// One reader of the card with how it fits this machine now.
typedef _Rated = (ModelCatalogEntry, FitVerdict);

/// Why a reader's download must wait, in the order its row says it: the
/// software (Ollama off or too old), the disk ([needBytes] with 2 GiB to
/// spare, «fino a» when [upTo]), another download, an install of Ollama;
/// null when it can start. The status line of «Leggere le immagini» asks
/// the same before its own «Scarica».
///
/// Ollama off is said with how it starts on this machine ([ollamaOffNote]
/// of Ollama's [unit], null while it is read): the catalog's own line
/// cannot know it. Read [unit] only then ([ollamaUnitWhenOff]).
String? readerDownloadBlocker({
  required FitVerdict fit,
  required int needBytes,
  required int? freeBytes,
  required bool upTo,
  required DownloadJob? running,
  required bool installing,
  OllamaUnit? unit,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return (fit.downloadBlocker == ollamaOffBlocker
          ? ollamaOffNote(unit, l10n: t)
          : fit.downloadBlocker) ??
      diskVerdict(missingBytes: needBytes, freeBytes: freeBytes, upTo: upTo) ??
      (running != null
          ? t.irOtherDownload(running.label)
          : installing
          ? t.irOtherDownload(t.irOllamaInstall)
          : null);
}

/// Ollama's unit when [fit] waits for Ollama to answer, null otherwise: a
/// row asks `systemctl` only when it has something to say with it. For a
/// widget's `build`, watched.
OllamaUnit? ollamaUnitWhenOff(WidgetRef ref, FitVerdict fit) =>
    fit.downloadBlocker == ollamaOffBlocker
    ? ref.watch(ollamaUnitProvider).valueOrNull
    : null;

/// «Consigliati per questa macchina» (spec 2026-11-20-images-settings): the
/// readers of the curated catalog, rated on this machine now by [fitOf]
/// (with what this machine measured of them, when it did), three first by
/// [suggestionsFor] and the rest under «Mostra tutti (N)», where the ones
/// that do not suit stand with their reason.
///
/// One action per row, and a download only on a click whose label names
/// the size («Scarica e usa · 3,1 GB»). One download at a time for the
/// whole app, through [modelDownloadsProvider]: its progress and «Annulla»
/// on its row, a failure left on its row, the other rows waiting and
/// saying why. A model that fits only once the GPU is free brings the one
/// button that frees it ([GpuBlockNote]), once per card.
class ReaderSuggestions extends ConsumerStatefulWidget {
  const ReaderSuggestions({super.key});

  @override
  ConsumerState<ReaderSuggestions> createState() => _ReaderSuggestionsState();
}

class _ReaderSuggestionsState extends ConsumerState<ReaderSuggestions> {
  /// What the last «Ferma …» or «Togli …» said.
  ({bool ok, String message})? _freed;

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    // Nothing to rate on until the machine is read.
    if (profile == null) return const SizedBox.shrink();
    final reader = ref.watch(
      extendedSettingsProvider.select((s) => s.ollamaVisionModel.trim()),
    );
    final inventory = ref.watch(ollamaInventoryProvider).valueOrNull;
    final now = ref.watch(gpuNowProvider);
    final software = ref.watch(softwareFactsProvider);
    final measures = ref.watch(readerVramProvider);

    final installedIds = <String>{
      for (final m in inventory ?? const <OllamaInstalledModel>[])
        if (catalogEntryForTag(m.name) case final entry?) entry.id,
    };
    final rated = <_Rated>[
      for (final entry in readerEntries)
        (
          entry,
          fitOf(
            entry,
            profile,
            now,
            software: software,
            measuredVramBytes: measures[entry.ollamaTag]?.totalBytes,
            installed: installedIds.contains(entry.id),
          ),
        ),
    ];
    // A superseded reader only once installed; a model never shown here
    // (Android, a cloud tag) is not counted.
    bool shown(_Rated r) =>
        r.$2.listed && (r.$1.suggest || installedIds.contains(r.$1.id));
    final suitable = [
      for (final r in rated)
        if (shown(r) && r.$2.suitable) r,
    ];
    final unsuitable = [
      for (final r in rated)
        if (shown(r) && !r.$2.suitable) r,
    ];
    if (suitable.isEmpty && unsuitable.isEmpty) return const SizedBox.shrink();

    final top = [
      for (final entry in suggestionsFor(
        rated,
        installedIds: installedIds,
        gpuHeld: now?.holder != null,
      ))
        rated.firstWhere((r) => identical(r.$1, entry)),
    ];
    final rest = [
      for (final r in suitable)
        if (!top.any((t) => identical(t.$1, r.$1))) r,
    ];
    final holder = now?.holder;
    final block = holder == null ? null : freeingBlockFor(holder);
    bool atRest(List<_Rated> rows) =>
        rows.any((r) => r.$2.fit == Fit.fitsWhenStopped);
    final noteOnTop = block != null && atRest(top);
    final noteInAll = block != null && !noteOnTop && atRest(rest);

    final row = _RowContext(
      // The one rule of who reads: a chat model that reads the images
      // stands in for the chosen reader.
      chatReads:
          ref.watch(readingStatusProvider).kind == ReadingKind.chatEngine,
      reader: reader,
      installedIds: installedIds,
      inUseId: reader.isEmpty ? null : catalogEntryForTag(reader)?.id,
      measures: measures,
      gpuShortName: profile.usableGpu?.shortName,
      ollamaVersion: software.ollamaUp ? software.ollamaVersion : null,
    );
    // Ollama off holds every download back for the same reason: said once,
    // over the rows, not again on each.
    final offNote =
        suitable.any(
          (r) =>
              r.$2.downloadBlocker == ollamaOffBlocker &&
              !installedIds.contains(r.$1.id),
        )
        ? ollamaOffNote(
            ref.watch(ollamaUnitProvider).valueOrNull,
            l10n: context.l10n,
          )
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.rsSuggested,
          style: TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (offNote != null) ...[
          SettingsWarning(offNote),
          const SizedBox(height: 8),
        ],
        for (final r in top) ...[_row(r, row), const SizedBox(height: 6)],
        if (noteOnTop) _gpuNote(block),
        ParamExpansion(
          id: 'reading.all',
          title: context.l10n.pgShowAll(suitable.length + unsuitable.length),
          children: [
            for (final r in rest) ...[_row(r, row), const SizedBox(height: 6)],
            if (noteInAll) _gpuNote(block),
            if (unsuitable.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(context.l10n.rsUnsuitable, style: SettingsText.fieldLabel),
              const SizedBox(height: 6),
              for (final r in unsuitable) ...[
                _row(r, row),
                const SizedBox(height: 6),
              ],
            ],
            Text(
              context.l10n.rsCheckedOn(checkedOnIt(imageCatalogCheckedOn)),
              style: SettingsText.detail,
            ),
          ],
        ),
      ],
    );
  }

  Widget _row(_Rated rated, _RowContext c) {
    final (entry, fit) = rated;
    final tag = entry.ollamaTag!;
    final key = ModelDownloads.ollamaKey(tag);
    final downloads = ref.watch(modelDownloadsProvider);
    final running = downloads.running;
    final job = running?.key == key ? running : null;
    final installed = c.installedIds.contains(entry.id);
    final size = sizeGb(entry.downloadBytes);

    Widget? action;
    Widget? secondary;
    String? underLine;
    String? blocker;
    Widget? blockerAction;
    // A model that does not suit has its reason in its pill, and nothing
    // to do.
    if (fit.suitable) {
      // While it downloads, its progress and «Annulla» say it all.
      if (job == null) {
        secondary = IconButton(
          tooltip: context.l10n.rsCopyCommand,
          visualDensity: VisualDensity.compact,
          iconSize: 16,
          color: Colors.white70,
          icon: Icon(AppIcons.copy),
          onPressed: () => _copy(tag),
        );
      }
      if (installed && c.inUseId == entry.id) {
        final said = c.chatReads
            ? context.l10n.rsChosenChat
            : context.l10n.machineInUse;
        action = Semantics(
          label: '$tag, ${said[0].toLowerCase()}${said.substring(1)}',
          excludeSemantics: true,
          child: Text(
            said,
            style: TextStyle(
              // «In uso» of the engine cards ([inUseLabelColor],
              // model_rating_colors.dart), a quarter lighter for the row:
              // in the light theme it read 4,1:1 (measured).
              color: Color.lerp(inUseLabelColor, Colors.white, 0.25),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      } else if (installed) {
        action = _named(
          context.l10n.rsUseTag(tag),
          () => _use(tag),
          SettingsAction(
            label: context.l10n.rsUse,
            weight: ActionWeight.quiet,
            onPressed: () => _use(tag),
          ),
        );
      } else {
        final probe = ref.watch(machineProbeProvider);
        final free = ref
            .watch(diskFreeProvider(probe.ollamaStorePath()))
            .valueOrNull;
        // A pull that stopped midway may have left part of it in Ollama:
        // its size is then at most what it needs.
        final upTo = downloads.pulledPartly.contains(key);
        underLine =
            '${upTo ? context.l10n.rsInArchiveUpTo(size) : context.l10n.rsInArchive(size)}'
            '${free == null ? '' : context.l10n.rsFree(diskGb(free))}';
        if (job == null) {
          final installing = ref.watch(
            ollamaJobsProvider.select((j) => j.installing),
          );
          blocker = readerDownloadBlocker(
            fit: fit,
            needBytes: entry.downloadBytes,
            freeBytes: free,
            upTo: upTo,
            running: running,
            installing: installing,
            unit: ollamaUnitWhenOff(ref, fit),
            l10n: context.l10n,
          );
          final min = entry.minOllama;
          final have = c.ollamaVersion;
          if (fit.downloadBlocker != null &&
              min != null &&
              have != null &&
              compareVersions(have, min) < 0) {
            // An update restarts Ollama: it waits for the download under
            // way, and says so here, beside the button clicked.
            final update = SettingsAction(
              label: context.l10n.rsUpdateOllama,
              icon: AppIcons.refresh,
              weight: ActionWeight.quiet,
              busy: installing,
              onPressed: running == null ? _updateOllama : null,
            );
            blockerAction = running == null
                ? update
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      update,
                      Text(
                        context.l10n.irOtherDownload(running.label),
                        style: catalogRowDetail,
                      ),
                    ],
                  );
          }
          // With no reader yet the first one downloaded is the reader.
          final verb = c.reader.isEmpty
              ? context.l10n.rsDownloadUse
              : context.l10n.commonDownload;
          final onPressed = blocker == null
              ? () => _pull(entry, use: c.reader.isEmpty)
              : null;
          action = _named(
            '$verb $tag · $size GB',
            onPressed,
            SettingsAction(
              label: '$verb · $size GB',
              icon: AppIcons.download,
              onPressed: onPressed,
            ),
          );
        }
      }
    }

    final total = job?.totalBytes;
    return CatalogRow(
      key: ValueKey('reading.row.$tag'),
      actionBesideFrom: 520,
      entry: entry,
      name: tag,
      fit: fit,
      measured: c.measures[tag],
      gpuShortName: c.gpuShortName,
      action: action,
      secondary: secondary,
      underLine: underLine,
      // Ollama off is said over the rows, for all of them.
      blocker: fit.downloadBlocker == ollamaOffBlocker ? null : blocker,
      blockerAction: blockerAction,
      progressLine: job?.progressLineAt(ref.read(downloadClockProvider)()),
      progress: total == null || total <= 0
          ? null
          : (job!.doneBytes / total).clamp(0.0, 1.0),
      onCancel: job == null
          ? null
          : () => ref.read(modelDownloadsProvider.notifier).cancel(),
      failure: downloads.failures[key],
      note: downloads.notes[key],
    );
  }

  /// [child] read as [label] (the model it is for, with the size): one
  /// node, its tap the button's.
  Widget _named(String label, VoidCallback? onPressed, Widget child) =>
      Semantics(
        label: label,
        button: true,
        enabled: onPressed != null,
        onTap: onPressed,
        excludeSemantics: true,
        child: child,
      );

  Widget _gpuNote(GpuBlock block) {
    final freed = _freed;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GpuBlockNote(
            block: block,
            onStart: () => setState(() => _freed = null),
            onResult: (result) {
              if (mounted) setState(() => _freed = result);
            },
          ),
          if (freed != null)
            Text(
              freed.message,
              style: freed.ok
                  ? SettingsText.detail
                  : TextStyle(color: SettingsText.errorColor, fontSize: 12),
            ),
        ],
      ),
    );
  }

  void _pull(ModelCatalogEntry entry, {required bool use}) {
    unawaited(
      ref
          .read(modelDownloadsProvider.notifier)
          .pullOllama(
            entry.ollamaTag!,
            expectedBytes: entry.downloadBytes,
            forImages: true,
            useForImages: use,
          ),
    );
  }

  void _use(String tag) {
    final settings = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(ollamaVisionModel: tag));
  }

  /// «Aggiorna Ollama»: the same action as «Installazione di Ollama».
  void _updateOllama() => unawaited(
    ref.read(ollamaJobsProvider.notifier).install(LocalAiInstallMethod.script),
  );

  Future<void> _copy(String tag) async {
    await Clipboard.setData(ClipboardData(text: 'ollama pull $tag'));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.rsCopied)));
  }
}

/// What every row of the card reads the same.
class _RowContext {
  const _RowContext({
    required this.chatReads,
    required this.reader,
    required this.installedIds,
    required this.inUseId,
    required this.measures,
    required this.gpuShortName,
    required this.ollamaVersion,
  });

  /// The chat model reads the images now: the chosen reader waits.
  final bool chatReads;

  /// The reader saved now; '' for none.
  final String reader;
  final Set<String> installedIds;

  /// The catalog id of the reader in use.
  final String? inUseId;
  final Map<String, ReaderMeasure> measures;
  final String? gpuShortName;

  /// The version of the Ollama that answers.
  final String? ollamaVersion;
}
