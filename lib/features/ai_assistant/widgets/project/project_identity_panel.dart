import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/brand_apply/generators.dart'
    show kitStackHasNoInterface;
import '../../../../core/services/brand_apply/project_probe.dart'
    show readProjectBytes;
import '../../../../core/services/logo_raster.dart';
import '../../../../core/services/svg_to_png.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/theme/palette_suggest.dart';
import '../../../dashboard/providers/brand_apply_provider.dart'
    show brandApplyBusyProvider;
import '../../../dashboard/providers/project_identity_provider.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../research/context_field.dart';
import '../../research/proposal_reload_token.dart';
import '../../services/project_identity_service.dart';
import 'identity_logo_controller.dart';
import 'identity_logo_section.dart';
import 'identity_palette_section.dart';
import 'identity_section.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'unsaved_edits.dart';

export 'identity_logo_controller.dart' show PickedLogo;

/// Editor for a project's identity — name, tagline, logo, palette with its
/// contrast, schemes and fonts — saved to `.brainiac/identity.json`. It
/// shares `projectIdentityProvider` with the header and the Kit card.
/// Frame-less: lives inside a docked or floating panel that supplies the
/// title bar.
///
/// What the form edits is a draft; the file only changes on «Salva» — except
/// the logo, whose files are written the moment they are chosen (the logo is
/// a file, not a field). The draft is never replaced under the user's hands:
/// when the file changes while it has unsaved edits, the form keeps them and
/// says the file moved on.
class ProjectIdentityPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// Called after a write that reached the disk (a save, a logo), so whoever
  /// shows the identity elsewhere can refresh.
  final VoidCallback? onSaved;

  /// «Applica al progetto ▸»; the button is there only when this is.
  final VoidCallback? onApply;

  /// The file the user picks for the logo; null when they cancel. Defaults
  /// to the system file picker. Injected in tests.
  final Future<PickedLogo?> Function()? pickLogo;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  const ProjectIdentityPanel({
    super.key,
    required this.projectPath,
    this.onSaved,
    this.onApply,
    this.pickLogo,
    this.dirty,
  });

  @override
  ConsumerState<ProjectIdentityPanel> createState() =>
      _ProjectIdentityPanelState();
}

class _ProjectIdentityPanelState extends ConsumerState<ProjectIdentityPanel>
    with ReportsUnsavedEdits<ProjectIdentityPanel>
    implements IdentityLogoHost {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  /// The logo block: choosing, importing, converting and removing the logo
  /// files, and what the block shows meanwhile.
  late final IdentityLogoController _logo = IdentityLogoController(this)
    ..addListener(_onLogoChanged);

  void _onLogoChanged() {
    if (mounted) setState(() {});
  }

  late final TextEditingController _name = TextEditingController();
  late final TextEditingController _tagline = TextEditingController();
  late final TextEditingController _fontDisplay = TextEditingController();
  late final TextEditingController _fontBody = TextEditingController();
  late final TextEditingController _fontMono = TextEditingController();

  /// What the form shows and saves (but for the logo and the ledger, which
  /// are read from the provider when saving).
  late ProjectIdentity _draft;

  /// The identity the form last saw in the provider.
  ProjectIdentity? _known;
  ProviderSubscription<ProjectIdentity?>? _subscription;

  /// Bumps when the colour fields must start again from [_draft].
  int _gen = 0;

  /// Palette fields whose text is not a colour right now.
  final Set<String> _invalid = {};

  /// The draft as it was before the first «Suggerisci dal primario» of a
  /// run, while «Annulla» can put its palette back: until the palette is
  /// edited some other way, the form is saved or it starts again from the
  /// file.
  ProjectIdentity? _beforeSuggest;

  bool _justSaved = false;
  bool _saveFailed = false;

  /// The form as it was last seeded from the provider or written: what
  /// [hasUnsavedEdits] compares the draft with. For a project with no
  /// identity yet — or with an identity.json nobody can read — it is the
  /// defaults, so a form nobody touched has nothing unsaved even though
  /// «Salva» may write it.
  late ProjectIdentity _baseline;

  /// Whether the form holds something the file does not: the draft differs
  /// from [_baseline], or a colour field holds text that is not a colour yet
  /// (an edit «Salva» refuses, and one the guard that asks before the panel
  /// closes must not lose). Focus, caret moves and typing a value back are
  /// not edits. This is the dirty notion; whether «Salva» is on is
  /// [_formOk] besides.
  @override
  bool get hasUnsavedEdits =>
      _invalid.isNotEmpty || _formContentDiffers(_baseline, _draft);

  /// The file changed on disk while the form held unsaved edits. It holds
  /// while they do: once the form says what the file says (or is saved),
  /// nothing is kept from before and the notice goes.
  bool _fileMoved = false;

  /// A save of ours is under way.
  bool _saving = false;

  /// A write of ours is under way — a save or a logo operation: the
  /// provider's echo of it is not news.
  bool get _busy => _saving || _logo.busy;
  bool _extracting = false;
  String? _paletteMessage;

  /// The project is a stack the Kit writes no colour file for (an API, a
  /// bot, a CLI, a library: Kit spec §8), read once per panel open: its
  /// palette is collapsed under one line until «Apri comunque».
  bool _noInterface = false;
  bool _paletteOpen = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(ProjectIdentityPanel old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath) _attach();
  }

  @override
  void dispose() {
    _subscription?.close();
    _logo.dispose();
    for (final c in [_name, _tagline, _fontDisplay, _fontBody, _fontMono]) {
      c.dispose();
    }
    super.dispose();
  }

  ProviderListenable<ProjectIdentity?> get _provider =>
      projectIdentityProvider(widget.projectPath);

  ProjectIdentityNotifier get _notifier =>
      ref.read(projectIdentityProvider(widget.projectPath).notifier);

  /// Starts from the identity of [ProjectIdentityPanel.projectPath]. The
  /// first time, and again for another project.
  void _attach() {
    _subscription?.close();
    _known = ref.read(_provider);
    _seed(_known);
    _justSaved = false;
    _saveFailed = false;
    _fileMoved = false;
    _paletteMessage = null;
    _logo.attach(_known?.logo);
    _noInterface = kitStackHasNoInterface(widget.projectPath);
    _paletteOpen = false;
    _subscription = ref.listenManual(_provider, _onIdentity);
  }

  /// Puts [identity] — or the defaults for a project that has none — in the
  /// form.
  void _seed(ProjectIdentity? identity) {
    _draft = identity ?? _defaults();
    _baseline = _draft;
    _name.text = _draft.name;
    _tagline.text = _draft.tagline;
    _fontDisplay.text = _draft.fonts.display ?? '';
    _fontBody.text = _draft.fonts.body ?? '';
    _fontMono.text = _draft.fonts.mono ?? '';
    _invalid.clear();
    _beforeSuggest = null;
    _gen++;
  }

  ProjectIdentity _defaults() => ProjectIdentity.defaults(
    name: _defaultName(widget.projectPath),
    primary: brandColorFromColor(HudTheme.indigo),
  );

  /// The folder's name in Title Case: `palestra_pro` → «Palestra Pro».
  static String _defaultName(String projectPath) {
    final words = p
        .basename(projectPath)
        .split(RegExp(r'[-_.\s]+'))
        .where((w) => w.isNotEmpty);
    final name = [
      for (final w in words)
        String.fromCharCode(w.runes.first).toUpperCase() +
            String.fromCharCodes(w.runes.skip(1)),
    ].join(' ');
    if (name.isEmpty) return 'Progetto';
    return name.runes.length > ProjectIdentity.maxNameChars
        ? String.fromCharCodes(name.runes.take(ProjectIdentity.maxNameChars))
        : name;
  }

  /// The identity in the provider changed (a save of ours, a refresh after a
  /// run, an agent, an editor). Only a change to what the form edits matters
  /// to the form; the logo section watches the provider by itself.
  void _onIdentity(ProjectIdentity? previous, ProjectIdentity? next) {
    final before = _known;
    if (next == before) return;
    _known = next;
    _logo.syncInfo(next?.logo);
    if (_busy || !_formContentDiffers(before, next)) return;
    if (hasUnsavedEdits) {
      setState(() {
        _fileMoved = true;
        // The edits are kept, and from now on they are measured against the
        // file as it is: typed back to what the form started from, they
        // still differ from it; typed to what it says, they are gone.
        _baseline = next ?? _defaults();
      });
    } else {
      setState(() {
        _seed(next);
        _justSaved = false;
        _saveFailed = false;
        _fileMoved = false;
      });
    }
  }

  /// Whether [a] and [b] differ in anything the form edits (not the logo,
  /// the ledger or the timestamp).
  static bool _formContentDiffers(ProjectIdentity? a, ProjectIdentity? b) {
    if (a == null || b == null) return a != b;
    final x = a.toJson();
    final y = b.toJson();
    for (final key in const ['name', 'tagline', 'colors', 'schemes', 'fonts']) {
      if ('${x[key]}' != '${y[key]}') return true;
    }
    return false;
  }

  // ── Editing ───────────────────────────────────────────────────────────

  void _edit(ProjectIdentity next) => setState(() {
    _draft = next;
    _justSaved = false;
  });

  void _editFonts() => _edit(
    _draft.copyWith(
      fonts: IdentityFonts(
        display: identityFamilyOf(_fontDisplay.text),
        body: identityFamilyOf(_fontBody.text),
        mono: identityFamilyOf(_fontMono.text),
      ),
    ),
  );

  /// A colour field changed the draft: whatever it changed, the suggestion
  /// before it is no longer the last word on the palette.
  void _editPalette(ProjectIdentity next) {
    _beforeSuggest = null;
    _edit(next);
  }

  void _markValid(String id, bool valid) => setState(() {
    if (valid) {
      _invalid.remove(id);
    } else {
      _invalid.add(id);
      // Typing in a colour field is an edit of the palette too.
      _beforeSuggest = null;
    }
  });

  void _suggest() => setState(() {
    final next = suggestFromPrimary(_draft);
    // The suggestion depends on the primary alone, so a second click makes
    // the same colours again: «Annulla» keeps the palette from before the
    // first one. A suggestion that changes nothing has nothing to take back.
    if (next != _draft) _beforeSuggest ??= _draft;
    _draft = next;
    _justSaved = false;
    _paletteMessage = null;
    _invalid.clear();
    _gen++;
  });

  /// «Annulla»: the colours the last suggestion replaced go back in the
  /// draft; what else was edited meanwhile (the name, the fonts) stays.
  void _undoSuggest() {
    final before = _beforeSuggest;
    if (before == null) return;
    setState(() {
      _draft = _draft.copyWith(
        primary: before.primary,
        secondary: before.secondary,
        accent: before.accent,
        background: before.background,
        surface: before.surface,
        text: before.text,
      );
      _beforeSuggest = null;
      _justSaved = false;
      _invalid.clear();
      _gen++;
    });
  }

  Future<void> _extract() async {
    final l10n = context.l10n;
    final png = ref.read(_provider)?.logo?.png;
    if (png == null || _extracting) return;
    setState(() {
      _extracting = true;
      _paletteMessage = null;
    });
    String? message;
    var colors = const <BrandColor>[];
    try {
      // The project's own file only (no symbolic link, at most 4 MB).
      final bytes = readProjectBytes(widget.projectPath, '.brainiac/$png');
      final raster = bytes == null ? null : await LogoRaster.decode(bytes);
      if (raster == null) {
        message = l10n.idCantReadLogo;
      } else {
        colors = await LogoRaster.dominant(raster);
        if (colors.isEmpty) message = l10n.idNoColors;
      }
    } catch (_) {
      message = l10n.idCantReadLogo;
    }
    if (!mounted) return;
    setState(() {
      _extracting = false;
      _paletteMessage = message;
      if (colors.isEmpty) return;
      // The three most frequent colours of the logo, most frequent first, are
      // the primary, the secondary and the accent; the neutrals stay.
      _draft = _draft.copyWith(
        primary: colors[0],
        secondary: colors.length > 1 ? colors[1] : _draft.secondary,
        accent: colors.length > 2 ? colors[2] : _draft.accent,
      );
      _beforeSuggest = null;
      _justSaved = false;
      _invalid.clear();
      _gen++;
    });
  }

  // ── Saving ────────────────────────────────────────────────────────────

  /// Over its limit as `identity.json` counts it — in code points, which a
  /// flag or a joined emoji has more of than the one character the field's
  /// own counter sees — so a save would be refused.
  static bool _tooLong(String text, int max) => text.runes.length > max;

  bool get _formOk =>
      _draft.name.trim().isNotEmpty &&
      !_tooLong(_draft.name, ProjectIdentity.maxNameChars) &&
      !_tooLong(_draft.tagline, ProjectIdentity.maxTaglineChars) &&
      _invalid.isEmpty &&
      identityFontOk(_draft.fonts.display) &&
      identityFontOk(_draft.fonts.body) &&
      identityFontOk(_draft.fonts.mono);

  /// Writes the form, with the logo and the ledger `identity.json` holds now:
  /// they are not the form's, and the shared state may be behind the disk
  /// (a logo written while the panel was closed). [service] and [notifier]
  /// are read by the caller before anything is awaited, so a panel closed
  /// meanwhile still writes through them.
  Future<bool> _persist(
    ProjectIdentityService service,
    ProjectIdentityNotifier notifier,
    String projectPath,
  ) async {
    final disk = service.load(projectPath);
    final form = _draft;
    final ok = await notifier.save(
      form.copyWith(logo: disk?.logo, applied: disk?.applied ?? const {}),
    );
    if (ok) {
      if (mounted) _known = ref.read(_provider);
      // What was written is the new «saved»; an edit made while it was being
      // written stays unsaved.
      _baseline = form;
    }
    return ok;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await _persist(
      ref.read(projectIdentityServiceProvider),
      _notifier,
      widget.projectPath,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      // Unsaved edits stay «to save» when the write failed: [_baseline] did
      // not move.
      _justSaved = ok;
      _saveFailed = !ok;
      if (ok) {
        _fileMoved = false;
        // The suggestion is in the file now: nothing left to take back.
        _beforeSuggest = null;
      }
    });
    if (ok) widget.onSaved?.call();
  }

  /// A proposal was accepted or discarded from the banner: the file may have
  /// changed, and the form follows it unless it holds edits.
  void _proposalChanged() {
    _notifier.reload();
    widget.onSaved?.call();
  }

  // ── Logo ──────────────────────────────────────────────────────────────
  // The logo block is [IdentityLogoController]; what follows is what it asks
  // of the form.

  void _onDrop(DropDoneDetails details) {
    _logo.setDragging(false);
    final item = details.files.firstOrNull;
    if (item == null || _logo.blocked) return;
    if (item is DropItemDirectory || item.path.isEmpty) {
      _logo.refuseDrop();
      return;
    }
    unawaited(_logo.importDropped(item.path));
  }

  @override
  IdentityLogoDeps deps() {
    final notifier = _notifier;
    final service = ref.read(projectIdentityServiceProvider);
    final projectPath = widget.projectPath;
    return IdentityLogoDeps(
      projectPath: projectPath,
      service: service,
      converter: ref.read(svgToPngProvider),
      reload: notifier.reload,
      persist: () => _persist(service, notifier, projectPath),
      onSaved: widget.onSaved,
    );
  }

  @override
  bool get saving => _saving;

  @override
  bool get formOk => _formOk;

  @override
  IdentityLogo? get logo => ref.read(_provider)?.logo;

  @override
  Future<PickedLogo?> Function()? get pickOverride => widget.pickLogo;

  @override
  IdentitySaveState saveState() =>
      (baseline: _baseline, saved: _justSaved, failed: _saveFailed);

  @override
  void restoreSaveState(IdentitySaveState state) {
    if (!mounted) return;
    setState(() {
      _baseline = state.baseline;
      _justSaved = state.saved;
      _saveFailed = state.failed;
    });
  }

  @override
  void markSaved() {
    if (!mounted) return;
    setState(() {
      _justSaved = true;
      _saveFailed = false;
    });
  }

  @override
  Future<bool> confirmRemove({required bool both}) =>
      confirmRemoveLogo(context, both: both);

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _logo.l10n = context.l10n;
    final identity = ref.watch(_provider);
    final corrupt = ref.watch(
      projectIdentityCorruptProvider(widget.projectPath),
    );
    // Behind a symbolic link the store neither reads nor writes the file:
    // no save can replace it, so «Salva» stays off and the notice says why.
    final linked =
        ref.watch(projectIdentityCorruptReasonProvider(widget.projectPath)) ==
        ProjectIdentityStore.linkReason;
    final linkedFolder =
        ref.watch(projectIdentityLinkedPartProvider(widget.projectPath)) ==
        '.brainiac';
    final proposalsToken = ref.watch(
      proposalReloadTokenProvider(widget.projectPath),
    );
    final applying = ref.watch(brandApplyBusyProvider);
    // No identity to compare with: a new project, or a file nobody can read.
    // Both start from the defaults, which «Salva» may write as they are (an
    // unreadable file is overwritten like an empty place), and which are not
    // an edit to lose: dirty stays false until the user changes something.
    final noIdentity = identity == null;
    final unsaved = hasUnsavedEdits;
    reportUnsavedEdits(unsaved);
    // The notice is about edits the file moved under: gone with them.
    if (!unsaved) _fileMoved = false;
    final canSave = (unsaved || noIdentity) && _formOk && !_busy && !linked;
    final canApply = identity != null && !unsaved && !_busy;

    return ProjectPanelSaveShortcut(
      enabled: canSave,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectPanelHeader(
            icon: AppIcons.palette,
            title: context.l10n.idTitle,
            hint: context.l10n.idHint,
            trailing: IdentitySaveChip(unsaved: unsaved || noIdentity),
          ),
          ProposalBanner(
            projectPath: widget.projectPath,
            field: ContextField.identity,
            onChanged: _proposalChanged,
            reloadToken: proposalsToken,
          ),
          if (corrupt)
            IdentityNotice(
              key: const Key('identity-corrupt'),
              text: !linked
                  ? context.l10n.idUnreadable
                  : linkedFolder
                  ? context.l10n.idFolderLink
                  : context.l10n.idFileLink,
            ),
          if (_fileMoved)
            IdentityNotice(
              key: Key('identity-file-moved'),
              text: context.l10n.idFileMoved,
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IdentitySection(
                    title: context.l10n.idName,
                    icon: AppIcons.edit,
                    hint: context.l10n.idNameHint,
                    child: TextField(
                      key: const Key('identity-name'),
                      controller: _name,
                      maxLength: ProjectIdentity.maxNameChars,
                      buildCounter:
                          (
                            _, {
                            required currentLength,
                            required isFocused,
                            maxLength,
                          }) => null,
                      onChanged: (v) => _edit(_draft.copyWith(name: v)),
                      decoration: identityInputDecoration(
                        hint: context.l10n.idNameField,
                        error: _draft.name.trim().isEmpty
                            ? context.l10n.idNameRequired
                            : _tooLong(
                                _draft.name,
                                ProjectIdentity.maxNameChars,
                              )
                            ? context.l10n.idTooLong
                            : null,
                      ),
                    ),
                  ),
                  IdentitySection(
                    title: context.l10n.idTagline,
                    icon: AppIcons.stickyNote,
                    hint: context.l10n.idTaglineHint,
                    child: TextField(
                      key: const Key('identity-tagline'),
                      controller: _tagline,
                      maxLength: ProjectIdentity.maxTaglineChars,
                      // Counted as identity.json counts it (code points, as
                      // «Troppo lungo» does), not as the field does (what
                      // the screen shows: a flag is one there and two here).
                      buildCounter:
                          (
                            context, {
                            required currentLength,
                            required isFocused,
                            maxLength,
                          }) => Text(
                            '${_draft.tagline.runes.length}/'
                            '${ProjectIdentity.maxTaglineChars}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                      onChanged: (v) => _edit(_draft.copyWith(tagline: v)),
                      decoration: identityInputDecoration(
                        hint: context.l10n.idTaglineField,
                        error:
                            _tooLong(
                              _draft.tagline,
                              ProjectIdentity.maxTaglineChars,
                            )
                            ? context.l10n.idTooLong
                            : null,
                      ),
                    ),
                  ),
                  DropTarget(
                    onDragEntered: (_) => _logo.setDragging(true),
                    onDragExited: (_) => _logo.setDragging(false),
                    onDragDone: _onDrop,
                    child: IdentityLogoSection(
                      projectPath: widget.projectPath,
                      // The monogram that stands in for a missing logo wears
                      // the colour and the name being edited; the logo files
                      // are the saved identity's.
                      identity: (identity ?? _draft.copyWith(logo: null))
                          .copyWith(name: _draft.name, primary: _draft.primary),
                      svgBytes: _logo.svgBytes,
                      dragging: _logo.dragging,
                      busy: _busy,
                      message: _logo.message,
                      onPick: _logo.pick,
                      onRemove: _logo.remove,
                      onRemovePng: () => _logo.remove(kind: LogoKind.png),
                      onRemoveSvg: () => _logo.remove(kind: LogoKind.svg),
                      onConvertSvg: _logo.rsvg == null
                          ? null
                          : _logo.convertSvg,
                    ),
                  ),
                  if (_noInterface)
                    _NoInterfaceLine(
                      open: _paletteOpen,
                      onToggle: () => setState(() {
                        _paletteOpen = !_paletteOpen;
                        // Closed, the colour fields leave the tree and take
                        // their typing with them, as when a scheme goes away.
                        if (!_paletteOpen) {
                          _invalid.clear();
                          _gen++;
                        }
                      }),
                    ),
                  if (!_noInterface || _paletteOpen)
                    KeyedSubtree(
                      key: ValueKey(_gen),
                      child: IdentityPaletteSection(
                        draft: _draft,
                        onChanged: _editPalette,
                        onValidChanged: _markValid,
                        onSuggest: _suggest,
                        onUndoSuggest: _beforeSuggest == null
                            ? null
                            : _undoSuggest,
                        onExtract: identity?.logo?.png != null && !_extracting
                            ? _extract
                            : null,
                        message: _paletteMessage,
                      ),
                    ),
                  IdentitySection(
                    title: context.l10n.idSchemes,
                    icon: AppIcons.sunrise,
                    hint: context.l10n.idSchemesHint,
                    child: SegmentedButton<ColorSchemes>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: ColorSchemes.both,
                          label: Text(context.l10n.idLightDark),
                        ),
                        ButtonSegment(
                          value: ColorSchemes.light,
                          label: Text(context.l10n.idLightOnly),
                        ),
                        ButtonSegment(
                          value: ColorSchemes.dark,
                          label: Text(context.l10n.idDarkOnly),
                        ),
                      ],
                      selected: {_draft.schemes},
                      onSelectionChanged: (s) => setState(() {
                        _draft = _draft.copyWith(schemes: s.single);
                        _justSaved = false;
                        // The fields of a scheme that went away take their
                        // typing with them.
                        _invalid.clear();
                        _gen++;
                      }),
                    ),
                  ),
                  IdentityFontsSection(
                    display: _fontDisplay,
                    body: _fontBody,
                    mono: _fontMono,
                    onChanged: _editFonts,
                  ),
                ],
              ),
            ),
          ),
          IdentityFooter(
            child: ProjectPanelSaveBar(
              dirty: unsaved,
              canSave: canSave,
              justSaved: _justSaved,
              failedFile: _saveFailed ? 'identity.json' : null,
              onSave: _save,
              leading: widget.onApply == null
                  ? null
                  : IdentityApplyButton(
                      enabled: canApply,
                      applying: applying,
                      onApply: widget.onApply!,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The palette of a stack with no interface: one line saying where its
/// colours go, and the toggle that opens the palette anyway (or closes it
/// again). Collapsed, it is the whole «Palette» block.
class _NoInterfaceLine extends StatelessWidget {
  final bool open;
  final VoidCallback onToggle;

  const _NoInterfaceLine({required this.open, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final toggle = TextButton(
      key: const Key('identity-palette-toggle'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onToggle,
      child: Text(open ? context.l10n.idCloseAgain : context.l10n.idOpenAnyway),
    );
    final line = Text(
      context.l10n.idNoUi,
      style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
    );
    if (!open) {
      return IdentitySection(
        title: context.l10n.idPalette,
        icon: AppIcons.palette,
        trailing: toggle,
        child: line,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: line),
          const SizedBox(width: 8),
          toggle,
        ],
      ),
    );
  }
}
