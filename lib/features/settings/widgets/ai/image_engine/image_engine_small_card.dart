import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_state.dart' show ggufBroken;
import '../../../../../core/image_engine/image_suggestions.dart';
import '../../../../../core/image_engine/model_types.dart';
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/image_suggestions_provider.dart';
import '../../../providers/machine_providers.dart';
import '../../../screens/pages/image_functions_page.dart';
import '../../../screens/pages/image_models_page.dart';
import '../../../screens/pages/image_suggestions_page.dart';
import '../../settings_card.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import '../fit_pill.dart';
import 'icon_watermark.dart';
import 'template_row.dart';

/// The three doors of the image engine's deck, beside ComfyUI's big card
/// (spec 2026-11-23-image-engine-deck, §2): each a small card with its
/// summary, that opens its page.
enum ImageDeckDoor {
  /// What this ComfyUI can do, and what is ready ([ImageFunctionsPage]).
  functions('Funzioni', AppIcons.sparkles),

  /// What its models folder holds, by type ([ImageModelsPage]).
  models('Modelli', AppIcons.library),

  /// What to download for this machine ([ImageSuggestionsPage]).
  suggestions('Consigliati', AppIcons.star);

  const ImageDeckDoor(this.label, this.icon);

  /// [label] in the language of [t].
  String labelIn(AppLocalizations t) => switch (this) {
    ImageDeckDoor.functions => t.scFunctions,
    ImageDeckDoor.models => t.scModels,
    ImageDeckDoor.suggestions => t.scSuggested,
  };

  /// Its name, on the card and for Orca.
  final String label;

  /// Its glyph: small beside the name, very large as the card's watermark
  /// ([IconWatermark]).
  final IconData icon;
}

/// One small card of the image engine's deck, as the engine deck's small
/// cards are made (`EngineSmallCard`): its glyph and name, a summary of its
/// page, and its glyph very large behind it all as ink ([IconWatermark]).
///
/// - «Funzioni»: how many functions are ready («12 pronte»), of how many
///   («su 219 in ComfyUI»), the three with the most ready («Da testo a
///   immagine 4 / 31»), and the urgent line when ComfyUI-GGUF is on the
///   disk but did not load. The numbers are the page's own
///   ([imageFunctionsSummaryProvider]): its «Tutte» chip says the same.
/// - «Modelli»: what the models folder holds («100,0 GB sul disco · 25
///   file»), the three heaviest types, and what is free on its disk.
/// - «Consigliati»: the first three that suit this machine now and that
///   this ComfyUI can run, each with its maker's logo, name, size and pill,
///   and when the sources answered.
///
/// The whole card is one button that opens the page, for a tap, Enter or
/// Orca, which hears its name and its summary («Funzioni, 12 pronte su
/// 219»). Shown only with ComfyUI as the image engine: with «Nessuno» the
/// deck asks nothing of ComfyUI and reads nothing of its folder.
class ImageEngineSmallCard extends ConsumerWidget {
  const ImageEngineSmallCard({super.key, required this.door});

  final ImageDeckDoor door;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final face = switch (door) {
      ImageDeckDoor.functions => _functions(context, ref),
      ImageDeckDoor.models => _models(context, ref),
      ImageDeckDoor.suggestions => _suggestions(context, ref),
    };
    return SettingsCard(
      padding: EdgeInsets.zero,
      // Also cuts the watermark where it goes past the card's edge.
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Behind everything: Orca never hears it, and a tap goes through
          // it to the card.
          Positioned.fill(child: IconWatermark(icon: door.icon)),
          _Door(
            inkKey: ValueKey('image.deck.${door.name}'),
            door: door,
            said: face.said,
            onOpen: () => _open(context),
            children: face.body,
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context) => unawaited(switch (door) {
    ImageDeckDoor.functions => ImageFunctionsPage.open(context),
    ImageDeckDoor.models => ImageModelsPage.open(context),
    ImageDeckDoor.suggestions => ImageSuggestionsPage.open(context),
  });

  /// «Funzioni»: the page's summary, or why there is none yet.
  _Face _functions(BuildContext context, WidgetRef ref) {
    final read = ref.watch(comfyTemplatesProvider);
    final index = ref.watch(modelFolderIndexProvider);
    final setup = ref.watch(comfySetupProvider).valueOrNull;
    final facts = ref.watch(comfyNodeFactsProvider).valueOrNull;
    final broken = ggufBroken(
      folders: setup?.customNodeFolders ?? const [],
      facts: facts,
    );
    final ggufWords = context.l10n.scGgufBroken;
    final urgent = [
      if (broken) ...[
        const SizedBox(height: 10),
        SettingsWarning(
          ggufWords,
          key: ValueKey('image.deck.functions.urgent'),
        ),
      ],
    ];
    final tail = broken ? ', $ggufWords' : '';
    final waiting = read.valueOrNull == null
        ? read.isLoading
              ? context.l10n.scReadingWorkflows
              : read.hasError
              ? context.l10n.scCantReadWorkflows
              : context.l10n.scNoWorkflowsYet
        : !index.hasValue
        ? index.hasError
              ? context.l10n.rrCantRead
              : context.l10n.rrReading
        : null;
    if (waiting != null) {
      return (
        said: '${_spoken(waiting)}$tail',
        body: [
          Text(waiting, style: SettingsText.helper),
          ...urgent,
        ],
      );
    }
    final summary = ref.watch(imageFunctionsSummaryProvider);
    final ready = context.l10n.scReady(summary.ready);
    return (
      said: context.l10n.scReadyOf(ready, '${summary.total}', tail),
      body: [
        Text(
          ready,
          key: const ValueKey('image.deck.functions.ready'),
          style: _big,
        ),
        Text(
          context.l10n.scOfInComfy('${summary.total}'),
          key: const ValueKey('image.deck.functions.total'),
          style: SettingsText.helper,
        ),
        ..._examples(ref),
        if (summary.top.isNotEmpty) const SizedBox(height: 8),
        for (final (function, readyOf, totalOf) in summary.top)
          _Line(
            key: ValueKey('image.deck.functions.line.${function.name}'),
            label: function.label,
            figure: '$readyOf / $totalOf',
          ),
        ...urgent,
      ],
    );
  }

  /// Up to three examples of what is ready here: the previews ComfyUI
  /// ships with its ready workflows, the most used first; asked only while
  /// ComfyUI answers. Nothing when none is ready.
  List<Widget> _examples(WidgetRef ref) {
    final snapshot = ref.watch(comfyTemplatesProvider).valueOrNull;
    if (snapshot == null || snapshot.fromCache) return const [];
    final ready =
        ref.watch(imageFunctionRowsProvider).where((r) => r.ready).toList()
          ..sort((a, b) => b.template.usage.compareTo(a.template.usage));
    if (ready.isEmpty) return const [];
    return [
      const SizedBox(height: 10),
      ExcludeSemantics(
        child: Row(
          key: const ValueKey('image.deck.functions.examples'),
          children: [
            for (final (i, r) in ready.take(3).indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: TemplatePreview(
                  name: r.template.name,
                  video: videoFunctions.contains(r.function),
                  ask: true,
                  cover: true,
                  coverHeight: 64,
                ),
              ),
            ],
            for (var i = ready.length; i < 3; i++) ...[
              const SizedBox(width: 6),
              const Expanded(child: SizedBox.shrink()),
            ],
          ],
        ),
      ),
    ];
  }

  /// «Modelli»: what the folder holds, its three heaviest types and the room
  /// left on its disk; or why the folder is not read.
  _Face _models(BuildContext context, WidgetRef ref) {
    final read = ref.watch(modelFolderIndexProvider);
    final folder = ref.watch(imageModelsFolderProvider);
    final free = ref.watch(diskFreeProvider(folder.path)).valueOrNull;
    final freeLine = [
      if (free != null) ...[
        const SizedBox(height: 8),
        Text(
          context.l10n.scFree(diskGb(free)),
          key: const ValueKey('image.deck.models.free'),
          style: SettingsText.detail,
        ),
      ],
    ];
    final index = read.valueOrNull;
    final why = index == null
        ? read.hasError
              ? context.l10n.rrCantRead
              : context.l10n.rrReading
        : !index.rootExists
        ? index.rootIsLink
              ? context.l10n.scRootLink
              : context.l10n.scRootMissing
        : index.files.isEmpty
        ? context.l10n.scNoModels
        : null;
    if (index == null || why != null) {
      return (
        said: _spoken(why!),
        body: [
          Text(why, style: SettingsText.helper),
          ...freeLine,
        ],
      );
    }
    final groups = installedByType(index, usedBy: const {});
    final bytes = groups.fold(0, (sum, g) => sum + g.bytes);
    final files = groups.fold(0, (sum, g) => sum + g.files.length);
    // A folder read only in part (ruling R61): what was read is the least.
    final atLeast = index.cutFolders.isEmpty ? '' : context.l10n.scAtLeast;
    final onDisk = context.l10n.scOnDisk(atLeast, vramGb(bytes));
    final heaviest =
        [
          for (final g in groups)
            if (g.files.isNotEmpty) g,
        ]..sort((a, b) {
          final byBytes = b.bytes.compareTo(a.bytes);
          return byBytes != 0 ? byBytes : a.type.index.compareTo(b.type.index);
        });
    return (
      said: onDisk,
      body: [
        Text(
          context.l10n.scFiles(onDisk, atLeast, '$files'),
          key: const ValueKey('image.deck.models.total'),
          style: _strong,
        ),
        const SizedBox(height: 6),
        for (final g in heaviest.take(3))
          _Line(
            key: ValueKey('image.deck.models.line.${g.type.name}'),
            label: g.type.label,
            figure: '${vramGb(g.bytes)} GB',
          ),
        ...freeLine,
      ],
    );
  }

  /// «Consigliati»: the first three that suit this machine now (spec
  /// §12.4: by how they fit, then how known, one per family) and that this
  /// ComfyUI can run, and when the sources answered.
  _Face _suggestions(BuildContext context, WidgetRef ref) {
    final read = ref.watch(imageSuggestionsProvider);
    // The previous snapshot stays while the next is rated (about every
    // 3 s, with the GPU's readings).
    final snapshot = read.valueOrNull;
    if (snapshot == null) {
      final line = read.hasError && !read.isLoading
          ? context.l10n.isCantRead
          : context.l10n.isAsking;
      return (
        said: _spoken(line),
        body: [Text(line, style: SettingsText.helper)],
      );
    }
    final now = ref.watch(suggestionsClockProvider)();
    // What this ComfyUI cannot run yet (ComfyUI-GGUF that does not load)
    // is no suggestion here, by its facts of now ([useBlockerOf]: the
    // snapshot's verdicts may be older), and only once they are read, as
    // the big card says: before, «ComfyUI è spento» would leave all out.
    final comfy = ref.watch(comfyFactsProvider);
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    bool runsHere(ImageSuggestion s) =>
        comfy == null ||
        profile == null ||
        useBlockerOf(s, profile, comfy) == null;
    final first = [
      for (final r in rankSuggestions(snapshot.ranked, readyIds: const {}))
        if (r.$2.suitable && runsHere(r.$1)) r,
    ].take(3).toList();
    final sources = shortSourcesLine(snapshot.sources, now, context.l10n);
    return (
      said: first.isEmpty
          ? context.l10n.scNoneHere
          : context.l10n.scForHere('${first.length}'),
      body: [
        if (first.isEmpty)
          Text(context.l10n.scNoneYet, style: SettingsText.helper),
        for (final (i, (suggestion, fit)) in first.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          _Suggestion(
            key: ValueKey('image.deck.suggestions.row.${suggestion.id}'),
            suggestion: suggestion,
            fit: fit,
          ),
        ],
        if (sources.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            sources,
            key: const ValueKey('image.deck.suggestions.sources'),
            style: SettingsText.detail,
          ),
        ],
      ],
    );
  }

  /// A line as Orca hears it after the card's name: without the closing
  /// «…» or full stop.
  static String _spoken(String line) =>
      line.replaceFirst(RegExp(r'[.…]+$'), '');

  /// «12 pronte»: the figure the card is about.
  static const _big = TextStyle(
    color: Colors.white,
    fontSize: 22,
    height: 1.15,
    fontWeight: FontWeight.w700,
  );

  /// «100,0 GB sul disco · 25 file».
  static const _strong = TextStyle(
    color: Colors.white,
    fontSize: 13.5,
    height: 1.3,
    fontWeight: FontWeight.w600,
  );
}

/// What a small card says: in its summary for Orca, after its name, and on
/// the card under its name.
typedef _Face = ({String said, List<Widget> body});

/// A line's words.
final _lineText = TextStyle(
  color: Colors.white.withValues(alpha: 0.92),
  fontSize: 12,
  height: 1.3,
);

/// A line's figure, at its end.
const _figureText = TextStyle(color: Colors.white70, fontSize: 12, height: 1.3);

/// The tappable card: one button for Orca, that says the card's name and
/// its summary, and says when it has the keyboard's focus.
///
/// In the deck's wide column the card is as tall as the deck gives it
/// (`EngineDeckWideLayout`): the tappable part takes the room its content
/// leaves, so a tap anywhere on the card opens the page. Anywhere else the
/// card is as tall as its content: a loose [Flexible] in a
/// [MainAxisSize.min] column is both, as in `EngineSmallCard`.
class _Door extends StatefulWidget {
  const _Door({
    required this.inkKey,
    required this.door,
    required this.said,
    required this.onOpen,
    required this.children,
  });

  final Key inkKey;
  final ImageDeckDoor door;
  final String said;
  final VoidCallback onOpen;
  final List<Widget> children;

  @override
  State<_Door> createState() => _DoorState();
}

class _DoorState extends State<_Door> {
  /// The button's focus, so its one node for Orca says when it has it: the
  /// InkWell's own focus is under the excluded semantics.
  final _focus = FocusNode(debugLabel: 'image-deck-door');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final door = widget.door;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: Semantics(
            button: true,
            focusable: true,
            focused: _focus.hasFocus,
            label: '${door.labelIn(context.l10n)}, ${widget.said}',
            onTap: widget.onOpen,
            excludeSemantics: true,
            child: InkWell(
              key: widget.inkKey,
              focusNode: _focus,
              onTap: widget.onOpen,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          door.icon,
                          size: 18,
                          color: Colors.white.withValues(alpha: 0.85),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            door.labelIn(context.l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...widget.children,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A line of a small card: its words, and its figure at the line's end. The
/// figure is never cut: where the two do not fit side by side (a card of
/// three in a row, large text) it goes under the words, and the words alone
/// are cut with «…» only when they are wider than the card.
class _Line extends StatelessWidget {
  const _Line({super.key, required this.label, required this.figure});

  final String label;
  final String figure;

  @override
  Widget build(BuildContext context) => Container(
    // As wide as the card: the figure at its end.
    width: double.infinity,
    padding: const EdgeInsets.only(top: 3),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 8,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _lineText,
        ),
        Text(figure, style: _figureText),
      ],
    ),
  );
}

/// One suggestion of «Consigliati»: its maker's logo and its name, then
/// its size and its pill, as the page's row says them.
class _Suggestion extends StatelessWidget {
  const _Suggestion({super.key, required this.suggestion, required this.fit});

  final ImageSuggestion suggestion;
  final FitVerdict fit;

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    final bytes = s.downloadBytes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ModelMark(
              model: s.maker ?? s.title,
              size: 16,
              gap: 6,
              fallback: Icon(
                AppIcons.fileImage,
                size: 16,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
            Expanded(
              child: Text(
                s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _lineText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 22),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (bytes != null)
                Text('${sizeGb(bytes)} GB', style: _figureText),
              // Scaled down rather than overflowing: «Adesso lento: in parte
              // sulla CPU» is wider than a card of three in a row.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: FitPill(fit),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
