import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_assets_scanner.dart';
import '../../../../core/brand_hub/brand_font_catalogue.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/brand_apply/brand_generator.dart';
import '../../../../core/services/brand_apply/generators.dart'
    show brandGeneratorsFor;
import '../../../../core/services/nullmotion/nullmotion_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/contrast.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import '../../../ai_assistant/widgets/project/project_identity_panel.dart';
import '../../providers/project_kit_provider.dart' show staleGeneratorsOf;
import 'brand_hub_panel.dart';
import 'brand_overview.dart';
import 'brand_preview.dart';
import 'brand_use_section.dart';

export 'brand_overview.dart' show BrandSection;

/// «Brand» of a project (redone on 2026-12-28): one page in seven sections,
/// on the Kit's thick glass. «Panoramica» shows the brand as it looks and the
/// next thing worth doing; then the name, the logo, the colours, the fonts,
/// the graphics, each with its files beside it; «Usa» writes the brand in the
/// project, takes it away as a ZIP or hands it to the agent.
///
/// The edits save by themselves, with «Annulla» to go back. A narrow panel
/// has the sections as tabs; a wide one has them as a list on the left, and
/// the brand on the right, changing as it is edited.
class ProjectBrandPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// The section shown first, and the one the page switches to when it opens
  /// the panel for it (the old «Hub del brand» opens on the logos). The page
  /// writes in it the one it is on.
  final ValueNotifier<BrandSection>? section;

  /// Told whether the editor holds edits it cannot save by itself.
  final ValueNotifier<bool>? dirty;

  /// «Applica al progetto»: opens the review.
  final VoidCallback? onApply;

  /// After a write that reached the disk (a save, a logo, a file).
  final VoidCallback? onSaved;

  /// A request was put in the chat's field: whoever has the chat shows it.
  final VoidCallback? onAsked;

  /// Passed to the hub; tests give a fake one.
  final NullMotionService? nullMotion;

  @visibleForTesting
  final BrandFilePick? pickFile;

  @visibleForTesting
  final BrandZipPick? pickZip;

  /// Has the edits still on their way to the file written now.
  final IdentityFlush? flush;

  const ProjectBrandPanel({
    super.key,
    required this.projectPath,
    this.section,
    this.dirty,
    this.onApply,
    this.onSaved,
    this.onAsked,
    this.nullMotion,
    this.pickFile,
    this.pickZip,
    this.flush,
  });

  /// From here the sections are a list on the left.
  static const double wideFrom = 780;

  /// From here the brand is on the right as well.
  static const double previewFrom = 1080;

  @override
  ConsumerState<ProjectBrandPanel> createState() => _ProjectBrandPanelState();
}

class _ProjectBrandPanelState extends ConsumerState<ProjectBrandPanel> {
  late BrandSection _section = widget.section?.value ?? BrandSection.overview;

  /// «Usa» stays mounted once opened: NullMotion may be running in it.
  late bool _useOpened = _section == BrandSection.use;

  final ScrollController _scroll = ScrollController();
  late BrandAssets _assets;
  late List<BrandGenerator> _generators;

  @override
  void initState() {
    super.initState();
    _read();
    widget.section?.addListener(_follow);
  }

  @override
  void didUpdateWidget(ProjectBrandPanel old) {
    super.didUpdateWidget(old);
    if (old.section != widget.section) {
      old.section?.removeListener(_follow);
      widget.section?.addListener(_follow);
    }
    if (old.projectPath != widget.projectPath) _read();
  }

  @override
  void dispose() {
    widget.section?.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  /// The brand's files and what the Kit can write: read when the page opens,
  /// when a section is turned and after a write, never in `build`.
  void _read() {
    _assets = BrandAssetsScanner.scanNow(widget.projectPath);
    _generators = brandGeneratorsFor(widget.projectPath);
  }

  void _follow() {
    final next = widget.section?.value;
    if (next != null && next != _section && mounted) _show(next);
  }

  void _show(BrandSection section) {
    setState(() {
      _section = section;
      if (section == BrandSection.use) _useOpened = true;
      _read();
    });
    widget.section?.value = section;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _saved() {
    if (mounted) setState(_read);
    widget.onSaved?.call();
  }

  void _ask(String prompt) {
    ref.read(composerPrefillProvider.notifier).state = prompt;
    widget.onAsked?.call();
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.bpAsked)));
  }

  @override
  Widget build(BuildContext context) => GlassPane(
    child: ProjectIdentityPanel(
      projectPath: widget.projectPath,
      autosave: true,
      flush: widget.flush,
      dirty: widget.dirty,
      onApply: widget.onApply,
      onSaved: _saved,
      layout: _layout,
    ),
  );

  Widget _layout(BuildContext context, IdentityForm form) {
    final generatorIds = {for (final g in _generators) g.id};
    final stale = form.saved == null
        ? const <String>[]
        : staleGeneratorsOf(form.saved!, applicable: generatorIds);
    // What the page shows is what the fields say, with the files on disk.
    final shown = form.saved == null
        ? null
        : form.draft.copyWith(logo: form.saved!.logo);
    final overview = BrandOverview(
      identity: shown,
      assets: _assets,
      applied: BrandOverview.appliedOf(
        form.saved,
        generators: generatorIds,
        stale: stale,
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= ProjectBrandPanel.wideFrom;
        final preview =
            box.maxWidth >= ProjectBrandPanel.previewFrom &&
            shown != null &&
            _section != BrandSection.overview;
        final page = SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_section != BrandSection.use)
                    KeyedSubtree(
                      key: ValueKey(_section),
                      child: _page(form, overview, preview: preview),
                    ),
                  if (_useOpened)
                    Offstage(
                      offstage: _section != BrandSection.use,
                      child: TickerMode(
                        enabled: _section == BrandSection.use,
                        child: _use(form, overview, stale),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: _tabs(overview),
              ),
            for (final n in form.notices)
              Padding(padding: const EdgeInsets.only(top: 10), child: n),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide) SizedBox(width: 236, child: _index(overview)),
                  Expanded(child: page),
                  if (preview)
                    SizedBox(
                      width: 316,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(4, 16, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            BrandHero(
                              projectPath: widget.projectPath,
                              identity: shown,
                            ),
                            BrandSamples(identity: shown, stacked: true),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Nothing to save yet, and the page says how to begin.
            if (form.saved != null ||
                form.unsaved ||
                _section != BrandSection.overview)
              _bar(form, overview),
          ],
        );
      },
    );
  }

  // ── Getting around ────────────────────────────────────────────────────

  static IconData _icon(BrandSection s) => switch (s) {
    BrandSection.overview => AppIcons.layoutGrid,
    BrandSection.name => AppIcons.edit,
    BrandSection.logo => AppIcons.brand,
    BrandSection.colors => AppIcons.palette,
    BrandSection.fonts => AppIcons.textSize,
    BrandSection.graphics => AppIcons.fileImage,
    BrandSection.use => AppIcons.sparkles,
  };

  String _label(BrandSection s) => context.l10n.bpSection(s.name);

  Widget _tabs(BrandOverview o) => GlassTabs<BrandSection>(
    selected: _section,
    onSelect: _show,
    tabs: [
      for (final s in BrandSection.values)
        GlassTab(
          s,
          // The bar has little room for the longest name.
          s == BrandSection.overview ? context.l10n.bpBrand : _label(s),
          _icon(s),
          key: ValueKey('brand.section.${s.name}'),
          mark: o.markOf(s),
        ),
    ],
  );

  Widget _index(BrandOverview o) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 16, 4, 16),
    children: [
      for (final s in BrandSection.values)
        GlassTile(
          key: ValueKey('brand.section.${s.name}'),
          icon: _icon(s),
          title: _label(s),
          subtitle: _state(s, o),
          selected: s == _section,
          trailing: _MarkDot(o.markOf(s)),
          onTap: () => _show(s),
        ),
    ],
  );

  /// How a section is doing, in a few words.
  String? _state(BrandSection s, BrandOverview o) {
    final t = context.l10n;
    final i = o.identity;
    return switch (s) {
      BrandSection.overview => null,
      BrandSection.name =>
        i == null
            ? t.bpStateNone
            : i.tagline.trim().isEmpty
            ? t.bpStateNoTagline
            : i.name,
      BrandSection.logo =>
        i?.logo == null
            ? t.bpStateNoLogo
            : o.logoWeak
            ? t.bpStateLogoWeak
            : t.bpStateFiles(_assets.logos.length),
      BrandSection.colors => switch (o.contrast) {
        null => t.bpStateNone,
        WcagLevel.fail => t.bpStateContrastLow,
        WcagLevel.aa => t.bpStateContrast('AA'),
        WcagLevel.aaa => t.bpStateContrast('AAA'),
      },
      BrandSection.fonts => t.bpStateFonts(o.fontsChosen),
      BrandSection.graphics =>
        _assets.graphics.isEmpty
            ? t.bpStateNoGraphics
            : t.bpStateFiles(_assets.graphics.length),
      BrandSection.use => brandAppliedLabel(t, o.applied),
    };
  }

  Widget _bar(IdentityForm form, BrandOverview o) {
    final t = context.l10n;
    final (icon, color, words) = form.saveFailed
        ? (AppIcons.error, GlassInk.danger, t.panelWriteFailed('identity.json'))
        : form.busy || form.autosaves
        ? (AppIcons.save, GlassInk.soft, t.bpSaving)
        : form.unsaved || form.saved == null
        ? (AppIcons.edit, GlassInk.warn, t.bpNotSaved)
        : (AppIcons.checkCircle, GlassInk.done, t.bpAllSaved);
    final state = Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              o.applied == BrandApplied.stale && !form.unsaved
                  ? '$words · ${t.bpAppliedStale}'
                  : words,
              key: const ValueKey('brand.save.state'),
              style: TextStyle(color: color, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        if (form.undo != null)
          GlassButton(
            key: const ValueKey('brand.undo'),
            label: t.boardUndo,
            icon: AppIcons.undo,
            tooltip: t.bpUndoTip,
            onPressed: form.undo,
          ),
        if (form.canSave && !form.autosaves)
          GlassButton(
            key: const ValueKey('panel-save'),
            label: t.commonSave,
            icon: AppIcons.save,
            primary: form.saved == null,
            onPressed: form.save,
          ),
        // «Usa» has it in the page.
        if (widget.onApply != null &&
            form.saved != null &&
            _section != BrandSection.use)
          GlassButton(
            key: const Key('identity-apply'),
            label: t.bhApply,
            icon: AppIcons.sparkles,
            primary: o.applied != BrandApplied.done,
            onPressed: form.apply,
          ),
      ],
    );
    // One line where they fit, the words above the buttons where they do not.
    return GlassBar(
      status: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 10,
        children: [state, buttons],
      ),
      actions: const [],
    );
  }

  // ── The sections ──────────────────────────────────────────────────────

  Widget _hub(IdentityForm form, Set<BrandHubPart> parts) => BrandHubPanel(
    projectPath: widget.projectPath,
    identity: form.saved,
    nullMotion: widget.nullMotion,
    pickFile: widget.pickFile,
    parts: parts,
    onChanged: _saved,
    onMakeLogo: form.importLogo,
    fontField: form.fontField,
    onShowIdentity: () => _show(BrandSection.name),
  );

  Widget _page(IdentityForm form, BrandOverview o, {required bool preview}) {
    final t = context.l10n;
    final i = o.identity;
    final children = switch (_section) {
      BrandSection.overview => _overview(form, o),
      BrandSection.name => [
        form.name,
        GlassSection(
          title: t.bpTaglineHelp,
          icon: AppIcons.sparkles,
          hint: t.bpTaglineHelpHint,
          child: GlassButton(
            key: const ValueKey('brand.ask.tagline'),
            label: t.bpAskTagline,
            icon: AppIcons.agents,
            expand: true,
            onPressed: () => _ask(t.bpAskTaglinePrompt(form.draft.name)),
          ),
        ),
      ],
      BrandSection.logo => [
        form.logo,
        if (i?.logo != null)
          GlassSection(
            title: t.bpGrounds,
            icon: AppIcons.visibilityOn,
            hint: t.bpGroundsHint,
            child: BrandLogoGrounds(
              projectPath: widget.projectPath,
              identity: i!,
            ),
          ),
        _hub(form, const {BrandHubPart.logos}),
      ],
      BrandSection.colors => [
        form.palette,
        form.schemes,
        if (i != null && !preview)
          GlassSection(
            title: t.bpSamples,
            icon: AppIcons.visibilityOn,
            hint: t.bpSamplesHint,
            child: BrandSamples(identity: i),
          ),
      ],
      BrandSection.fonts => [
        GlassSection(
          title: t.bpPairings,
          icon: AppIcons.sparkles,
          hint: t.bpPairingsHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final pair in BrandFontCatalogue.pairings)
                GlassTile(
                  key: ValueKey('brand.pairing.${pair.id}'),
                  title: t.bpPairing(pair.id),
                  subtitle: '${pair.display} · ${pair.body} · ${pair.mono}',
                  selected:
                      form.draft.fonts.display == pair.display &&
                      form.draft.fonts.body == pair.body &&
                      form.draft.fonts.mono == pair.mono,
                  onTap: () => form.setFonts(
                    display: pair.display,
                    body: pair.body,
                    mono: pair.mono,
                  ),
                ),
            ],
          ),
        ),
        _hub(form, const {BrandHubPart.fonts}),
      ],
      BrandSection.graphics => [
        _hub(form, const {BrandHubPart.graphics}),
      ],
      BrandSection.use => const <Widget>[],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _use(IdentityForm form, BrandOverview o, List<String> stale) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BrandUseSection(
        projectPath: widget.projectPath,
        identity: form.saved,
        assets: _assets,
        generators: _generators,
        stale: stale,
        applied: o.applied,
        applying: form.applying,
        onApply: form.apply,
        onAsk: _ask,
        pickZip: widget.pickZip,
      ),
      _hub(form, const {BrandHubPart.site, BrandHubPart.video}),
    ],
  );

  List<Widget> _overview(IdentityForm form, BrandOverview o) {
    final t = context.l10n;
    final i = o.identity;
    if (i == null) {
      return [
        GlassEmpty(
          icon: AppIcons.brand,
          title: t.bpEmptyTitle,
          text: t.bpEmptyText,
          actions: [
            GlassButton(
              key: const ValueKey('brand.create'),
              label: t.bpCreate,
              icon: AppIcons.add,
              primary: true,
              onPressed: () => _show(BrandSection.name),
            ),
            GlassButton(
              key: const ValueKey('brand.create.logo'),
              label: t.bpCreateFromLogo,
              icon: AppIcons.fileImage,
              onPressed: () => _show(BrandSection.logo),
            ),
          ],
        ),
      ];
    }
    final next = o.next;
    return [
      BrandHero(projectPath: widget.projectPath, identity: i),
      const SizedBox(height: 14),
      GlassButton(
        key: const ValueKey('brand.next'),
        label: _nextLabel(next, o),
        hint: next == null ? t.bpNextDoneHint : t.bpNextHint,
        icon: next == null ? AppIcons.checkCircle : AppIcons.arrowRight,
        tone: next == null ? KitTone.done : KitTone.going,
        expand: true,
        onPressed: () => _show(next ?? BrandSection.use),
      ),
      const SizedBox(height: 14),
      LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 640 ? 3 : 2;
          const gap = 10.0;
          final width = (box.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final s in BrandSection.values.skip(1))
                SizedBox(
                  width: width,
                  child: GlassTile(
                    key: ValueKey('brand.tile.${s.name}'),
                    margin: EdgeInsets.zero,
                    icon: _icon(s),
                    title: _label(s),
                    subtitle: _state(s, o),
                    trailing: _MarkDot(o.markOf(s)),
                    onTap: () => _show(s),
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 14),
      GlassSection(
        title: t.bpSamples,
        icon: AppIcons.visibilityOn,
        hint: t.bpSamplesHint,
        child: BrandSamples(identity: i),
      ),
    ];
  }

  String _nextLabel(BrandSection? next, BrandOverview o) {
    final t = context.l10n;
    return switch (next) {
      null => t.bpNextDone,
      BrandSection.logo => o.logoWeak ? t.bpNextLogoWeak : t.bpNextLogo,
      BrandSection.colors => t.bpNextColors,
      BrandSection.fonts => t.bpNextFonts,
      BrandSection.use => t.bpNextApply,
      _ => t.bpNextTagline,
    };
  }
}

/// How a section is doing, as a sign: its words are under the title.
class _MarkDot extends StatelessWidget {
  const _MarkDot(this.mark);

  final GlassMark? mark;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (mark) {
      null => (null, null),
      GlassMark.done => (AppIcons.checkCircle, GlassInk.done),
      GlassMark.warn => (AppIcons.warning, GlassInk.warn),
      GlassMark.going => (AppIcons.edit, GlassInk.going),
      GlassMark.todo => (AppIcons.circle, GlassInk.soft),
    };
    return icon == null
        ? const SizedBox.shrink()
        : ExcludeSemantics(child: Icon(icon, size: 17, color: color));
  }
}
