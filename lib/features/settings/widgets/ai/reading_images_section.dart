import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/services/engine_vision.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/logo_raster.dart';
import '../../../../core/services/ollama_admin.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/services/attachment_payload.dart'
    show maxImageBytes, maxSourceImageBytes;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/machine_providers.dart';
import '../../providers/model_downloads_provider.dart';
import '../../providers/ollama_inventory_provider.dart';
import '../../providers/ollama_jobs_provider.dart';
import '../../providers/reader_vram_provider.dart';
import '../../providers/reading_status_provider.dart';
import '../../services/reading_status.dart';
import '../settings_action.dart';
import '../settings_focus.dart';
import '../settings_input.dart';
import '../settings_switch_row.dart';
import '../settings_text.dart';
import 'capability_chip.dart';
import 'catalog_row.dart';
import 'model_params/param_controls.dart';
import 'reader_picker.dart';
import 'reader_suggestions.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Leggere le immagini» (spec 2026-11-20-images-settings): who reads an
/// attached image now, what the chat engine says it reads, the reader in
/// Ollama picked among the models that read, a name written by hand, the
/// readers suggested for this machine, and what leaves with a message.
///
/// It replaces the free field with fixed prose and a fixed `ollama pull
/// qwen2.5vl:7b`, which took any name and said «Installato» of a model that
/// reads no image. Nothing downloads on a pick or on a key: only «Scarica ·
/// X GB», which names its size.
class ReadingImagesSection extends ConsumerStatefulWidget {
  const ReadingImagesSection({super.key});

  @override
  ConsumerState<ReadingImagesSection> createState() =>
      _ReadingImagesSectionState();
}

/// One mebibyte: the chat's image limits are binary, as its «4 MB».
const _mib = 1024 * 1024;

class _ReadingImagesSectionState extends ConsumerState<ReadingImagesSection> {
  final _picker = GlobalKey<PopupMenuButtonState<String>>();
  late final _manual = TextEditingController(
    text: ref.read(extendedSettingsProvider).ollamaVisionModel,
  );
  final _manualFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _manualFocus.addListener(_onManualFocus);
    // What Ollama said before this section was built (another page read
    // the inventory first): measured once the frame is drawn.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure(ref.read(ollamaInventoryProvider).valueOrNull);
    });
  }

  /// How much each loaded reader really takes, from Ollama's own figures:
  /// the reader rows read it instead of the catalog's estimate.
  void _measure(List<OllamaInstalledModel>? inventory) =>
      ref.read(readerVramProvider.notifier).record(inventory);

  @override
  void dispose() {
    _manualFocus.removeListener(_onManualFocus);
    _manualFocus.dispose();
    _manual.dispose();
    super.dispose();
  }

  /// Leaving the field saves what it holds: the old field saved at every
  /// key, and each letter of a name was a reader for a moment.
  void _onManualFocus() {
    if (!_manualFocus.hasFocus && mounted) _saveManual();
  }

  void _saveManual() {
    final settings = ref.read(extendedSettingsProvider);
    final name = _manual.text.trim();
    if (name == settings.ollamaVisionModel.trim()) return;
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(ollamaVisionModel: name));
  }

  @override
  Widget build(BuildContext context) {
    // A reader picked elsewhere (the menu, «Usa per… → Immagini») shows in
    // the field, unless someone is writing in it.
    ref.listen(extendedSettingsProvider.select((s) => s.ollamaVisionModel), (
      _,
      next,
    ) {
      if (!_manualFocus.hasFocus && _manual.text != next) _manual.text = next;
    });
    ref.listen(
      ollamaInventoryProvider,
      (_, next) => _measure(next.valueOrNull),
    );
    final status = ref.watch(readingStatusProvider);
    final reader = <Widget>[
      _status(status),
      const SizedBox(height: 10),
      _chatEngine(),
      _useChatEngine(),
      const SizedBox(height: 14),
      ReaderPicker(key: const ValueKey('reading.picker'), menuKey: _picker),
      const SizedBox(height: 4),
      ParamExpansion(
        id: 'reading.manual',
        title: context.l10n.riManual,
        children: [
          // The label above the field, one node with it: filled, the
          // hint fades out of the semantics and the field would be
          // announced without a name.
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(context.l10n.riReaderName, style: SettingsText.fieldLabel),
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('reading.manual.field'),
                  controller: _manual,
                  focusNode: _manualFocus,
                  style: settingsInputText,
                  decoration: settingsInputDecoration(
                    hint: context.l10n.riReaderHint,
                  ),
                  onSubmitted: (_) => _saveManual(),
                ),
              ],
            ),
          ),
        ],
      ),
    ];
    final limits = <Widget>[
      Text(context.l10n.riFormats, style: SettingsText.detail),
      const SizedBox(height: 2),
      Text(
        // From the chat's own limits: over them a photo is «troppo
        // grande» and does not leave.
        context.l10n.riLimits(
          maxImageBytes ~/ _mib,
          LogoRaster.defaultMaxPixels ~/ 1000000,
          maxSourceImageBytes ~/ _mib,
        ),
        style: SettingsText.detail,
      ),
      const SizedBox(height: 2),
      Text(context.l10n.riNotAgent, style: SettingsText.detail),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        // Across the page: who reads on the left, the readers suggested for
        // this machine on the right. A traversal group each, as the stops
        // of the route.
        if (c.maxWidth >= MediaQuery.textScalerOf(context).scale(_sideBySide)) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                key: const ValueKey('reading.column.first'),
                flex: 9,
                child: SettingsTraversalGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...reader,
                      const SizedBox(height: 10),
                      ...limits,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 28),
              const Expanded(
                key: ValueKey('reading.column.second'),
                flex: 13,
                child: SettingsTraversalGroup(child: ReaderSuggestions()),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...reader,
            const SizedBox(height: 6),
            const ReaderSuggestions(),
            const SizedBox(height: 8),
            ...limits,
          ],
        );
      },
    );
  }

  /// From this width, larger with larger text, the suggested readers stand beside the reader.
  static const double _sideBySide = 960;

  /// Who reads an attached image now: the one rule the routing row reads
  /// too. A saved reader gone from Ollama offers its download when the
  /// catalog knows its size, suggests it and finds it fit for this machine,
  /// held back as its row would be (Ollama off or too old, the disk,
  /// another download, an install of Ollama) and followed here with its
  /// progress and «Annulla»; and always another pick.
  Widget _status(ReadingStatus status) {
    final amber = status.amber;
    final reader = status.reader;
    final missing = status.kind == ReadingKind.readerMissing && reader != null;
    final known = missing ? catalogEntryForTag(reader) : null;
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    final fit = known == null || profile == null
        ? null
        : fitOf(
            known,
            profile,
            ref.watch(gpuNowProvider),
            software: ref.watch(softwareFactsProvider),
            measuredVramBytes: ref
                .watch(readerVramProvider)[known.ollamaTag]
                ?.totalBytes,
          );
    // A superseded reader, or one that does not suit, gets no download:
    // only another pick.
    final entry = known != null && known.suggest && (fit?.suitable ?? false)
        ? known
        : null;
    final tag = entry?.ollamaTag;
    final downloads = ref.watch(modelDownloadsProvider);
    final key = tag == null ? null : ModelDownloads.ollamaKey(tag);
    final running = downloads.running;
    final job = key != null && running?.key == key ? running : null;
    final failure = key == null ? null : downloads.failures[key];
    String? blocker;
    if (entry != null && fit != null && job == null) {
      final probe = ref.watch(machineProbeProvider);
      blocker = readerDownloadBlocker(
        fit: fit,
        needBytes: entry.downloadBytes,
        freeBytes: ref
            .watch(diskFreeProvider(probe.ollamaStorePath()))
            .valueOrNull,
        upTo: downloads.pulledPartly.contains(key),
        running: running,
        installing: ref.watch(ollamaJobsProvider.select((j) => j.installing)),
        unit: ollamaUnitWhenOff(ref, fit),
        l10n: context.l10n,
      );
    }
    final total = job?.totalBytes;
    return Column(
      key: const ValueKey('reading.status'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                amber ? AppIcons.warning : AppIcons.visibilityOn,
                size: 15,
                color: amber ? HudTheme.amber : HudTheme.ok,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                status.sentence,
                style: TextStyle(
                  color: amber ? HudTheme.amber : Colors.white,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
        if (missing) ...[
          const SizedBox(height: 6),
          if (blocker != null) ...[
            Text(
              blocker,
              style: TextStyle(color: HudTheme.amber, fontSize: 12),
            ),
            const SizedBox(height: 4),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (entry != null && tag != null && job == null)
                SettingsAction(
                  label: context.l10n.riDownloadSize(
                    sizeGb(entry.downloadBytes),
                  ),
                  icon: AppIcons.download,
                  onPressed: blocker != null
                      ? null
                      : () => ref
                            .read(modelDownloadsProvider.notifier)
                            .pullOllama(
                              tag,
                              expectedBytes: entry.downloadBytes,
                              forImages: true,
                            ),
                ),
              SettingsAction(
                label: context.l10n.riPickAnother,
                weight: ActionWeight.quiet,
                onPressed: () => _picker.currentState?.showButtonMenu(),
              ),
            ],
          ),
          if (job != null) ...[
            const SizedBox(height: 6),
            DownloadProgress(
              line: job.progressLineAt(ref.read(downloadClockProvider)()),
              progress: total == null || total <= 0
                  ? null
                  : (job.doneBytes / total).clamp(0.0, 1.0),
              onCancel: () =>
                  ref.read(modelDownloadsProvider.notifier).cancel(),
            ),
          ],
          if (failure != null) ...[
            const SizedBox(height: 4),
            Text(
              failure,
              style: TextStyle(color: SettingsText.errorColor, fontSize: 12),
            ),
          ],
        ],
      ],
    );
  }

  /// «Leggi con il modello di chat»: only when the chat engine declares
  /// that its model reads images and a reader is set, the one time there is
  /// a choice. On (the default), the chat model reads them, with no second
  /// model in the GPU; off, the reader in Ollama does.
  Widget _useChatEngine() {
    final settings = ref.watch(extendedSettingsProvider);
    final reader = settings.ollamaVisionModel.trim();
    final reads =
        ref.watch(chatEngineVisionProvider).valueOrNull?.readsImages ?? false;
    if (!reads || reader.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SettingsSwitchRow(
        key: const ValueKey('reading.useChatEngine'),
        padding: EdgeInsets.zero,
        title: context.l10n.riUseChat,
        subtitle: context.l10n.riUseChatSub(reader),
        value: settings.visionUseChatEngine,
        onChanged: (on) => ref
            .read(extendedSettingsProvider.notifier)
            .setSettings(settings.copyWith(visionUseChatEngine: on)),
      ),
    );
  }

  /// What the chat engine says it reads, from its own signal; unknown is
  /// text only, an engine that is off is not guessed at.
  Widget _chatEngine() {
    final settings = ref.watch(extendedSettingsProvider);
    final engine = LocalAiPresets.backendForUrl(settings.aiTarget.baseUrl);
    final up =
        ref.watch(enginesLiveProvider).valueOrNull?.isUp(engine) ?? false;
    final vision = ref.watch(chatEngineVisionProvider);
    // While an engine that answers is still being asked, nothing: «non
    // dice» would flash before what it says.
    final line = vision.hasValue || vision.hasError || !up
        ? capabilityLine(
            vision.valueOrNull ?? EngineVision.unknown,
            engine: engine,
            model: chatModelLabel(settings, context.l10n),
            engineUp: up,
            l10n: context.l10n,
          )
        : null;
    return KeyedSubtree(
      key: const ValueKey('reading.chatEngine'),
      child: line == null
          ? const SizedBox.shrink()
          : Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (line.chip != null)
                  CapabilityChip(
                    line.chip!,
                    line.reads ? HudTheme.ok : Colors.white70,
                  ),
                Text(line.text, style: SettingsText.helper),
              ],
            ),
    );
  }
}
