import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart' show gib;
import '../../../../core/providers/ai_settings_providers.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/model_suggestions_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/model_downloads_provider.dart';
import '../../providers/ollama_inventory_provider.dart';
import '../../providers/ollama_jobs_provider.dart';
import '../../services/model_catalog.dart';
import '../settings_action.dart';
import '../settings_input.dart';
import '../settings_text.dart';
import 'model_rating_colors.dart' show ratingBadgeColors;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Scarica un modello nuovo», under the list of «Modelli di Ollama»: the
/// models recommended for this machine, each with its «Scarica»; the
/// catalog, with the card of the model picked there; and a name typed by
/// hand.
///
/// They were in «Modelli» (the recommended, the catalog, the name) and in
/// «Installazione di Ollama» («Scarica `<modello>` · N GB», which pulled the
/// model of the page's hidden field). Here the name to download is the one
/// of the row pressed, never the page's model: a pick in the catalog no
/// longer chooses the chat model, that happens in the engine's card. Only a
/// recommended model becomes the chat model, and only when its pull ends
/// well with Ollama in use ([OllamaJobs.download]); then its button says so,
/// «Scarica e usa», as the image readers' rows do, and so does its outcome.
/// The catalog's and the free name's «Scarica» only download.
///
/// Whether Ollama answers comes from the engines' probe, like the engine
/// cards: down, every «Scarica» waits and says why. One pull at a time for
/// the whole app: while one runs, nothing else starts. Its outcome is said
/// under the shop, not under the installation.
class OllamaModelShop extends ConsumerStatefulWidget {
  const OllamaModelShop({super.key});

  @override
  ConsumerState<OllamaModelShop> createState() => _OllamaModelShopState();
}

/// The recommended group: a neutral inset, as the installed models' one.
/// The colour belongs to the rows' states, not to the frame.
final _groupInset = BoxDecoration(
  color: Colors.white.withValues(alpha: 0.04),
  borderRadius: BorderRadius.circular(10),
);

const _groupHeading = TextStyle(
  color: Colors.white70,
  fontSize: 11,
  fontWeight: FontWeight.w600,
);

/// Past this length a name in a button is cut, and given whole in its
/// tooltip.
const _maxNameChars = 28;

/// «5,5 GB»: GiB the Italian way, as every size of the tab.
String _gb(double sizeGB) =>
    '${ModelSuggestionsService.formatGb((sizeGB * 1024).round())} GB';

/// The colour of a rating, from its hex.
Color _ratingColor(OllamaModelInfo model) =>
    Color(int.parse('FF${model.ratingColor.replaceAll('#', '')}', radix: 16));

/// One node for a screen reader: [label], the reason it waits in [hint],
/// the button's own tap. The tooltip and the visible words say the same to
/// the eye.
Widget _named(
  String label, {
  required String? hint,
  required VoidCallback? onTap,
  required Widget child,
}) => Semantics(
  label: label,
  hint: hint,
  button: true,
  enabled: onTap != null,
  onTap: onTap,
  excludeSemantics: true,
  child: child,
);

/// Why a «Scarica» waits while Ollama does not answer.

class _OllamaModelShopState extends ConsumerState<OllamaModelShop> {
  /// The model picked in the catalog; null before a pick.
  String? _picked;

  /// «Altro modello, per nome».
  final _free = TextEditingController();

  @override
  void dispose() {
    _free.dispose();
    super.dispose();
  }

  /// Pulls [name] with Ollama; [activate] makes it the chat model if the
  /// pull ends well with Ollama in use. [sizeGB], when known, is checked
  /// against the disk before anything starts.
  void _download(String name, {required bool activate, double? sizeGB}) {
    unawaited(
      ref
          .read(ollamaJobsProvider.notifier)
          .download(
            name,
            activate: activate,
            expectedBytes: sizeGB == null ? null : (sizeGB * gib).round(),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Up, down, or not answered yet (null): the engine cards' source.
    final up = ref.watch(
      enginesLiveProvider.select(
        (live) => live.valueOrNull?.isUp(LocalAiBackend.ollama),
      ),
    );
    // What Ollama has, read only while it answers: down, nobody knows, and
    // nothing is said to be missing. Null until it is read.
    final installed = up == true
        ? ref.watch(ollamaInventoryProvider).valueOrNull
        : null;
    final installedNames = installed == null
        ? null
        : {for (final m in installed) m.name};
    bool isInstalled(String name) =>
        installedNames != null &&
        ModelCatalog.isInstalled(name, installedNames);

    // A recommended pull becomes the chat model only with Ollama in use:
    // then its row says «Scarica e usa».
    final ollamaInUse = ref.watch(
      extendedSettingsProvider.select(
        (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.ollama,
      ),
    );
    final jobs = ref.watch(ollamaJobsProvider);
    // One download at a time for the whole app: a pull of this shop, a
    // reader's, a recipe's.
    final anyRunning =
        jobs.isDownloading ||
        ref.watch(modelDownloadsProvider.select((d) => d.running)) != null;
    final canPull = up == true && !anyRunning;

    final recommendedAsync = ref.watch(recommendedModelsProvider);
    final recommended = [
      for (final m in recommendedAsync.valueOrNull ?? const <OllamaModelInfo>[])
        if (m.availableFor(LocalAiBackend.ollama)) m,
    ].take(3).toList();
    final catalogAsync = ref.watch(allRatedModelsProvider);
    final catalog = [
      for (final m in catalogAsync.valueOrNull ?? const <OllamaModelInfo>[])
        if (m.availableFor(LocalAiBackend.ollama) && !isInstalled(m.name)) m,
    ];
    // Deduplicated: a menu wants one item per value.
    final seen = <String>{};
    final items = [
      for (final m in catalog)
        if (seen.add(m.name)) m,
    ];
    // A pick that left the catalog (installed meanwhile) is no pick.
    final picked = items.where((m) => m.name == _picked).firstOrNull;

    final log = jobs.log?.trim() ?? '';
    final showLog = jobs.lastJob == OllamaJob.download && log.isNotEmpty;

    final label = Text(
      context.l10n.osDownloadNew,
      style: SettingsText.fieldLabel,
    );
    // The two ways to a new model: from the catalog, or by its name. Side by
    // side where there is room ([_twoWays]), each with its label.
    final fromCatalog = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (catalogAsync.hasError && !catalogAsync.hasValue)
          Text(context.l10n.osNoCatalog, style: SettingsText.helper)
        else ...[
          _catalogMenu(items, picked),
          if (picked != null) ...[
            const SizedBox(height: 8),
            _PickedModelCard(model: picked),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: _catalogDownload(
                picked,
                pulling: jobs.downloadingModel == picked.name,
                down: up == false,
                onPressed: canPull
                    ? () => _download(
                        picked.name,
                        activate: false,
                        sizeGB: picked.sizeGB,
                      )
                    : null,
              ),
            ),
          ],
        ],
      ],
    );
    final byName = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.osByName, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        _freeName(canPull: canPull, down: up == false),
      ],
    );

    return LayoutBuilder(
      builder: (context, c) {
        // «Scrivi il nome qui sotto»: without a catalog, one under the
        // other.
        final wide =
            c.maxWidth >= MediaQuery.textScalerOf(context).scale(_twoWays) &&
            !(catalogAsync.hasError && !catalogAsync.hasValue);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!wide) ...[label, const SizedBox(height: 6)],
            if (recommended.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: _groupInset,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // A recommendation is a thumb up; green only the icon.
                        Icon(AppIcons.thumbsUp, size: 13, color: HudTheme.ok),
                        SizedBox(width: 6),
                        Text(context.l10n.osRecommended, style: _groupHeading),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final m in recommended)
                      _RecommendedRow(
                        key: ValueKey('ollama-shop.recommended.${m.name}'),
                        model: m,
                        installed: installedNames == null
                            ? null
                            : isInstalled(m.name),
                        down: up == false,
                        uses: ollamaInUse,
                        pulling: jobs.downloadingModel == m.name,
                        failed: jobs.failedDownload == m.name,
                        onDownload: canPull
                            ? () => _download(
                                m.name,
                                activate: true,
                                sizeGB: m.sizeGB,
                              )
                            : null,
                      ),
                  ],
                ),
              )
            else if (recommendedAsync.isLoading)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  context.l10n.osSearching,
                  style: SettingsText.helper,
                ),
              ),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [label, const SizedBox(height: 6), fromCatalog],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(child: byName),
                ],
              )
            else ...[
              fromCatalog,
              const SizedBox(height: 12),
              byName,
            ],
            if (showLog) ...[
              const SizedBox(height: 10),
              // The outcome of the last pull, under the shop that started it:
              // red when it failed, as every outcome of the tab.
              SelectableText(
                log,
                key: const ValueKey('ollama-shop.outcome'),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: jobs.failedDownload != null
                      ? SettingsText.errorColor
                      : Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// From this width the catalog and the name to type stand side by side.
  static const double _twoWays = 900;

  /// The catalog: what Ollama runs and does not have yet. A pick shows the
  /// model's card and its «Scarica»; it does not choose the chat model.
  Widget _catalogMenu(List<OllamaModelInfo> items, OllamaModelInfo? picked) {
    return DropdownButtonFormField<String>(
      key: const ValueKey('ollama-shop.catalog'),
      initialValue: picked?.name,
      // Bounded items: the Expanded in each one needs a width.
      isExpanded: true,
      style: settingsInputText,
      dropdownColor: HudTheme.panel,
      // The white at 70 % the dark theme gives: in the light one it was
      // grey 700, 1,2:1 on the field.
      iconEnabledColor: Colors.white70,
      // Not the decoration's hint: the dropdown paints that one with the
      // theme's grey, black on the card in the light theme.
      hint: Text(
        context.l10n.osFromCatalog,
        style: const TextStyle(color: Colors.white60),
      ),
      decoration: settingsInputDecoration(
        // The logo of the model picked; the brain before a pick, or for a
        // model with no known maker.
        prefixIcon: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: ModelMark(
            model: picked?.name,
            fallback: Icon(
              AppIcons.brain,
              size: 16,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        ),
      ).copyWith(prefixIconConstraints: const BoxConstraints(minWidth: 32)),
      // One line in the field: the two-line items would overflow it.
      selectedItemBuilder: (context) => [
        for (final m in items)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              m.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
      ],
      items: [
        for (final m in items)
          DropdownMenuItem<String>(
            key: ValueKey('ollama-shop.catalog.${m.name}'),
            value: m.name,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ModelMark(model: m.name, size: 16, gap: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        m.displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        m.ratingIcon,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      onChanged: (value) => setState(() => _picked = value),
    );
  }

  /// «Scarica `<nome>` · N GB» for the model picked in the catalog, or
  /// «Scarico `<nome>`…» while it comes. A long name is cut, and given whole
  /// in the tooltip.
  Widget _catalogDownload(
    OllamaModelInfo model, {
    required bool pulling,
    required bool down,
    required VoidCallback? onPressed,
  }) {
    final name = model.name;
    final shortened = name.length > _maxNameChars;
    final shown = shortened ? '${name.substring(0, _maxNameChars - 1)}…' : name;
    final size = model.sizeGB;
    final label = pulling
        ? (shortened
              ? context.l10n.osDownloadingShort(shown)
              : context.l10n.osDownloadingLong(shown))
        : size == null
        ? context.l10n.osDownloadName(shown)
        : context.l10n.osDownloadNameSize(shown, _gb(size));
    final action = SettingsAction(
      key: const ValueKey('ollama-shop.download'),
      label: label,
      icon: AppIcons.download,
      busy: pulling,
      onPressed: onPressed,
    );
    // The whole name for a screen reader, and in the tooltip when the
    // button cuts it.
    return _named(
      pulling
          ? context.l10n.osDownloadingShort(name)
          : context.l10n.osDownloadName(name),
      hint: down ? context.l10n.osDown : null,
      onTap: onPressed,
      child: shortened ? Tooltip(message: name, child: action) : action,
    );
  }

  /// «Altro modello, per nome»: Enter or «Scarica» pulls the name written,
  /// trimmed; an empty one does nothing. It never becomes the chat model by
  /// itself.
  Widget _freeName({required bool canPull, required bool down}) {
    void submit() {
      final name = _free.text.trim();
      if (name.isEmpty || !canPull) return;
      _download(name, activate: false);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('ollama-shop.free'),
            controller: _free,
            onSubmitted: (_) => submit(),
            style: settingsInputText,
            decoration: settingsInputDecoration(hint: 'es. qwen3:32b'),
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _free,
            builder: (context, value, _) {
              final onPressed = canPull && value.text.trim().isNotEmpty
                  ? submit
                  : null;
              return _named(
                context.l10n.osDownloadTyped,
                hint: down ? context.l10n.osDown : null,
                onTap: onPressed,
                child: SettingsAction(
                  key: const ValueKey('ollama-shop.free.download'),
                  label: context.l10n.osDownload,
                  icon: AppIcons.download,
                  weight: ActionWeight.quiet,
                  onPressed: onPressed,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One of «Consigliati per il tuo sistema»: its logo, name, rating and why;
/// whether it is on the disk and how much it weighs; «Scarica», or
/// «Installato» once Ollama has it.
///
/// The row is no button: its «Scarica» is, named after the model, so a
/// screen reader stops once, on the action. A tap on the row chose the
/// model as the chat model even when Ollama did not have it.
class _RecommendedRow extends StatelessWidget {
  const _RecommendedRow({
    super.key,
    required this.model,
    required this.installed,
    required this.down,
    required this.uses,
    required this.pulling,
    required this.failed,
    required this.onDownload,
  });

  final OllamaModelInfo model;

  /// Whether Ollama has it; null while nobody knows (Ollama down, or its
  /// list not read yet).
  final bool? installed;

  /// Ollama does not answer: «Scarica» waits, and says why.
  final bool down;

  /// Ollama is the engine in use: a pull that ends well makes this the chat
  /// model, and the button says it, «Scarica e usa».
  final bool uses;

  /// Its own pull is running.
  final bool pulling;

  /// Its last pull failed: the reason is under the shop.
  final bool failed;

  /// Null while it cannot start: Ollama down, or a pull running.
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final badge = ratingBadgeColors(_ratingColor(model));
    final size = model.sizeGB;
    // Not on the disk, said only when Ollama said so; unknown, the weight
    // alone.
    final String? weight = installed == true
        ? null
        : installed == false
        ? (size == null
              ? context.l10n.osNotYet
              : context.l10n.osNotYetSize(_gb(size)))
        : (size == null ? null : _gb(size));

    final Widget trailing;
    if (installed == true) {
      trailing = const _InstalledTag();
    } else {
      final verb = uses
          ? context.l10n.osDownloadAndUse
          : context.l10n.osDownload;
      final action = SettingsAction(
        label: pulling ? context.l10n.osDownloading : verb,
        icon: AppIcons.download,
        weight: ActionWeight.quiet,
        busy: pulling,
        onPressed: onDownload,
      );
      // One node for a screen reader, with the model's name.
      trailing = _named(
        pulling
            ? context.l10n.osDownloadingOf(model.displayName)
            : context.l10n.osVerbName(verb, model.displayName),
        hint: down ? context.l10n.osDown : null,
        onTap: onDownload,
        child: Tooltip(
          message: down
              ? context.l10n.osDown
              : '${context.l10n.osWithOllama(model.displayName)}'
                    '${uses ? context.l10n.osAndUse : ''}',
          child: action,
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          ModelMark(model: model.name, size: 24, gap: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        model.displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badge.fill,
                        border: Border.all(color: badge.border),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(
                        model.ratingIcon,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: badge.text,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  model.reason,
                  style: const TextStyle(color: Colors.white60, fontSize: 10),
                ),
                if (weight != null) ...[
                  const SizedBox(height: 3),
                  // White at 60 %: at 54 % it read at 4,35:1 on the row.
                  Text(
                    weight,
                    style: const TextStyle(color: Colors.white60, fontSize: 10),
                  ),
                ],
                // The reason is under the shop: without this line a failed
                // pull went back to «Scarica» in silence. The red that
                // reads, at 11 px.
                if (failed && installed != true) ...[
                  const SizedBox(height: 3),
                  Text(
                    context.l10n.osFailed,
                    style: TextStyle(
                      color: SettingsText.errorColor,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }
}

/// «Installato»: Ollama has it, nothing to download.
class _InstalledTag extends StatelessWidget {
  const _InstalledTag();

  /// Green lightened toward white: the plain green read too dark on its
  /// own tint.
  static final _ink = Color.lerp(HudTheme.ok, Colors.white, 0.3)!;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: HudTheme.ok.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        context.l10n.osInstalled,
        style: TextStyle(
          color: _ink,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// The card of the model picked in the catalog: logo, name, rating, what it
/// is, its size and the memory it needs, and why it suits this machine.
///
/// The memory says «memoria», not «RAM»: with a GPU the measure is its
/// VRAM. A model whose memory is not declared needs at least its file,
/// plus the context: «almeno» the file is a fact, «ignota» is not.
class _PickedModelCard extends StatelessWidget {
  const _PickedModelCard({required this.model});

  final OllamaModelInfo model;

  @override
  Widget build(BuildContext context) {
    final color = _ratingColor(model);
    final size = model.sizeGB;
    final vram = model.vramRequiredMB;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(color: color.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ModelMark(model: model.name, size: 24, gap: 8),
              Expanded(
                child: Text(
                  model.displayName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(model.ratingIcon, style: const TextStyle(fontSize: 12)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            model.description,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            children: [
              _DetailChip(
                icon: AppIcons.disk,
                label: size != null ? _gb(size) : context.l10n.osSizeUnknown,
              ),
              _DetailChip(
                icon: AppIcons.ram,
                label: vram != null
                    ? context.l10n.osMemory(
                        ModelSuggestionsService.formatGb(vram),
                      )
                    : size != null
                    ? context.l10n.osAtLeast(_gb(size))
                    : context.l10n.osMemUnknown,
              ),
              if (model.isQuantized)
                _DetailChip(icon: AppIcons.info, label: model.quantization),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            model.reason,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 10,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailChip extends StatelessWidget {
  const _DetailChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: Colors.white.withValues(alpha: 0.7)),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 10),
          ),
        ],
      ),
    );
  }
}
