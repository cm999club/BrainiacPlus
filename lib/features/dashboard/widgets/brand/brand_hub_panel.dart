import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_assets_editor.dart';
import '../../../../core/brand_hub/brand_assets_replacer.dart';
import '../../../../core/brand_hub/brand_assets_scanner.dart';
import '../../../../core/brand_hub/brand_font_roles.dart';
import '../../../../core/brand_hub/brand_image_size.dart';
import '../../../../core/brand_hub/brand_site.dart';
import '../../../../core/platform/system_open.dart';
import '../../../../core/services/nullmotion/nullmotion_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../ai_assistant/services/project_identity_model.dart';
import '../../../ai_assistant/services/project_identity_store.dart';
import 'brand_asset_dialog.dart';
import 'brand_asset_grid.dart';
import 'brand_font_preview.dart';
import 'nullmotion_panel.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Sceglie un file da importare per il [kind] dato, o null se l'utente
/// annulla. Iniettata nei test; in app apre il selettore di sistema.
typedef BrandFilePick = Future<String?> Function(BrandAssetKind kind);

/// The parts of the hub: the Brand page shows one or two at a time, each in
/// its own section.
enum BrandHubPart { logos, graphics, fonts, site, video }

/// The files of a project's brand (plan 2026-11-15; since 2026-12-28 inside
/// the sections of the Brand page): logos, graphics and fonts read from
/// `identity/`, added by picking or dropping, replaced and removed; where
/// each font comes from; the local site and NullMotion for video drafts.
class BrandHubPanel extends StatefulWidget {
  final String projectPath;

  /// L'identità del progetto, se è letta: senza, il sito non si genera.
  final ProjectIdentity? identity;
  final NullMotionService? nullMotion;
  final BrandFilePick? pickFile;

  /// After a write that reached the disk (a file added, replaced or
  /// removed, a font's source, the site): whoever shows the project reads
  /// its files again.
  final VoidCallback? onChanged;

  /// Shows the Identità tab of the Brand panel: the hub has no identity of
  /// its own to edit, and says where it lives when the site needs one.
  final VoidCallback? onShowIdentity;

  final Set<BrandHubPart> parts;

  /// Makes the image at a path the project's logo, with its place in
  /// `identity.json`; without it the hub only copies the file.
  final Future<void> Function(String path)? onMakeLogo;

  /// The field for a role's family, where the identity can be edited.
  final Widget Function(FontRole role)? fontField;

  const BrandHubPanel({
    super.key,
    required this.projectPath,
    this.identity,
    this.nullMotion,
    this.pickFile,
    this.onChanged,
    this.onShowIdentity,
    this.parts = const {...BrandHubPart.values},
    this.onMakeLogo,
    this.fontField,
  });

  /// Il sito in base all'identità: nome, tagline, colori del kit (sfondo e
  /// testo nello schema scuro, che è quello della landing), font e logo.
  static BrandSiteInput siteInputOf(ProjectIdentity id) {
    final logo = id.logo?.png ?? id.logo?.svg;
    return BrandSiteInput(
      name: id.name,
      tagline: id.tagline,
      primaryHex: id.primary.hex,
      backgroundHex: id.background.dark.hex,
      textHex: id.text.dark.hex,
      fontFamily: id.fonts.display ?? id.fonts.body,
      // The site lives in the project's root, the logo in .brainiac/.
      logoPath: logo == null ? null : '${BrandAssets.kitRoot}/$logo',
    );
  }

  @override
  State<BrandHubPanel> createState() => _BrandHubPanelState();
}

/// Takes the decoded copy of the image at [path] out of the cache: a file the
/// hub replaced or removed must not keep showing its old picture.
void forgetBrandImage(String path) =>
    PaintingBinding.instance.imageCache.evict(FileImage(File(path)));

class _BrandHubPanelState extends State<BrandHubPanel> {
  late BrandAssets _assets;
  late BrandFontRoles _roles;
  late final NullMotionService _nullMotion;
  bool _busy = false;

  /// The sizes the images say they have, read once per listing.
  Map<String, ({int width, int height})?> _sizes = const {};

  /// Where a file is being dragged over.
  BrandAssetKind? _dragging;

  /// The gallery's filter; null shows every shape.
  BrandImageShape? _shape;
  bool _allGraphics = false;

  /// The identity the hub shows: read from `identity.json` each time the
  /// editor closes or the Kit applies, so the hub and the Identità editor
  /// never show two different ones.
  ProjectIdentity? _identity;

  /// L'ultimo esito, in una riga sola: «Aggiunto …», «Sito in …», un errore.
  String? _note;
  bool _noteIsError = false;

  @override
  void initState() {
    super.initState();
    _identity = widget.identity;
    _scan();
    _roles = BrandFontRolesStore.load(widget.projectPath);
    _nullMotion =
        widget.nullMotion ??
        NullMotionService(
          repoPath: '${userHomeDir() ?? ''}/.brainiac/tools/NullMotion',
        );
  }

  @override
  void didUpdateWidget(BrandHubPanel old) {
    super.didUpdateWidget(old);
    if (old.identity != widget.identity) _identity = widget.identity;
  }

  /// La lingua dopo un'attesa: quella dell'app, italiano a pagina chiusa.
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  void _scan() {
    _assets = BrandAssetsScanner.scanNow(widget.projectPath);
    _sizes = {
      for (final f in [..._assets.logos, ..._assets.graphics])
        f: readBrandImageSize(BrandAssets.fileIn(widget.projectPath, f)),
    };
  }

  void _reload() {
    if (mounted) setState(_scan);
    widget.onChanged?.call();
  }

  void _say(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _note = text;
      _noteIsError = error;
    });
  }

  /// An outcome the user must not miss: the line under the hub (which may be
  /// off screen), a snackbar, and the same words to a screen reader.
  void _announce(String text, {bool error = false}) {
    _say(text, error: error);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 8)),
    );
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      Directionality.of(context),
    );
  }

  Future<T?> _guard<T>(Future<T> Function() op) async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await op();
    } catch (e) {
      if (mounted) _say(context.l10n.bhFailed('$e'), error: true);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(BrandAssetKind kind) async {
    final picked = await (widget.pickFile ?? _pickWithSystem)(kind);
    if (picked == null) return;
    final rel = await _guard(
      () => BrandAssetsEditor.import(
        projectPath: widget.projectPath,
        sourcePath: picked,
        kind: kind,
      ),
    );
    if (rel == null) return;
    _say(_t.bhAdded(rel.split('/').last));
    _reload();
  }

  Future<void> _makePrimary(String rel) async {
    final toLogo = widget.onMakeLogo;
    final old = _assets.primaryLogo;
    final ok = await _guard(() async {
      // The logo this one takes the place of stays among the variants.
      if (old != null) {
        await BrandAssetsEditor.keepPrimary(widget.projectPath, old);
      }
      toLogo == null
          ? await BrandAssetsEditor.makePrimary(widget.projectPath, rel)
          : await toLogo(BrandAssets.fileIn(widget.projectPath, rel));
      return true;
    });
    if (ok == null) return;
    for (final name in const ['identity/logo.png', 'identity/logo.svg']) {
      forgetBrandImage(BrandAssets.fileIn(widget.projectPath, name));
    }
    _say(_t.bhPrimaryIs(rel.split('/').last));
    _reload();
  }

  Future<void> _delete(String rel) async {
    final yes = await roomConfirm(
      context,
      title: context.l10n.bhDeleteQ(rel.split('/').last),
      body: context.l10n.bhDeleteBody,
      go: RoomAction(
        key: const ValueKey('brand.delete.confirm'),
        label: context.l10n.commonDelete,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!yes) return;
    final ok = await _guard(() async {
      await BrandAssetsEditor.delete(widget.projectPath, rel);
      return true;
    });
    if (ok == null) return;
    forgetBrandImage(BrandAssets.fileIn(widget.projectPath, rel));
    _say(_t.bhDeleted(rel.split('/').last));
    _reload();
  }

  /// La famiglia che il kit dà a un ruolo, se l'ha data.
  String? _familyOf(FontRole role) {
    final f = _identity?.fonts;
    return switch (role) {
      FontRole.display => f?.display,
      FontRole.body => f?.body,
      FontRole.mono => f?.mono,
    };
  }

  void _setRole(FontRole role, BrandFont? font) {
    final next = _roles.withRole(role, font);
    try {
      BrandFontRolesStore.save(widget.projectPath, next);
    } on StateError {
      _say(context.l10n.bhFontsLink, error: true);
      return;
    }
    _roles = next;
    _say(
      font == null
          ? context.l10n.bhFontCleared(context.l10n.bhFontRole(role.name))
          : context.l10n.bhRoleSet(
              context.l10n.bhFontRole(role.name),
              _sourceLabel(font.source),
            ),
    );
  }

  /// Carica un file font e lo assegna al ruolo: la famiglia è quella del kit.
  Future<void> _uploadFor(FontRole role) async {
    final picked = await (widget.pickFile ?? _pickWithSystem)(
      BrandAssetKind.font,
    );
    if (picked == null) return;
    final rel = await _guard(
      () => BrandAssetsEditor.import(
        projectPath: widget.projectPath,
        sourcePath: picked,
        kind: BrandAssetKind.font,
      ),
    );
    if (rel == null) return;
    _setRole(
      role,
      BrandFont(
        family: _familyOf(role) ?? rel.split('/').last.split('.').first,
        source: FontSource.uploaded,
        file: rel,
      ),
    );
    _reload();
  }

  /// La domanda prima di togliere il file vecchio: il guscio condiviso, come
  /// per «Elimina».
  Future<bool> _confirmReplace(String rel) => roomConfirm(
    context,
    title: context.l10n.bhReplaceQ(rel.split('/').last),
    body: context.l10n.bhReplaceBody,
    keepKey: const ValueKey('replace-cancel'),
    go: RoomAction(
      key: const ValueKey('brand.replace.confirm'),
      label: context.l10n.bhReplace,
      tone: RoomActionTone.danger,
      onPressed: () {},
    ),
  );

  /// «Sostituisci»: il file scelto prende il posto del vecchio nel suo ruolo
  /// (font di Titoli, Testo o Codice), e il vecchio esce dal brand. Il lavoro
  /// è in [BrandAssetsReplacer], che lo fa in ordine sicuro.
  Future<void> _replaceAsset(String rel, BrandAssetKind kind) async {
    final picked = await (widget.pickFile ?? _pickWithSystem)(kind);
    if (picked == null || !mounted) return;
    final next = await _guard(
      () => BrandAssetsReplacer.replace(
        widget.projectPath,
        rel,
        picked,
        kind,
        familyOf: _familyOf,
      ),
    );
    // Whatever the outcome, the list and the roles are read again: a failure
    // in the middle leaves the disk as it was, and the screen says so.
    _roles = BrandFontRolesStore.load(widget.projectPath);
    forgetBrandImage(BrandAssets.fileIn(widget.projectPath, rel));
    _reload();
    if (next == null) {
      if (_note != null) _announce(_note!, error: _noteIsError);
      return;
    }
    _announce(_t.bhReplaced(rel.split('/').last, next.split('/').last));
  }

  /// Il dettaglio di un file, e l'azione che l'utente sceglie lì.
  Future<void> _openAsset(String rel, BrandAssetKind kind) async {
    final choice = await showBrandAssetDialog(
      context,
      projectPath: widget.projectPath,
      rel: rel,
      kind: kind,
      isPrimary: kind == BrandAssetKind.logo && rel == _assets.primaryLogo,
      fontFamily: kind == BrandAssetKind.font
          ? _familyOf(FontRole.display) ?? rel.split('/').last
          : null,
    );
    if (choice == null || !mounted) return;
    if (choice.replace) {
      if (!await _confirmReplace(rel)) return;
      await _replaceAsset(rel, kind);
      return;
    }
    if (choice.makePrimary) await _makePrimary(rel);
    if (choice.delete) await _delete(rel);
    if (choice.role != null) {
      _setRole(
        choice.role!,
        BrandFont(
          family:
              _familyOf(choice.role!) ?? rel.split('/').last.split('.').first,
          source: FontSource.uploaded,
          file: rel,
        ),
      );
    }
  }

  String _sourceLabel(FontSource s) => switch (s) {
    FontSource.google => 'Google Fonts',
    FontSource.system => context.l10n.bhSystemSource,
    FontSource.uploaded => context.l10n.bhUploadedFile,
  };

  Future<void> _buildSite() async {
    final id = _identity;
    if (id == null) return;
    final r = await _guard(
      () => BrandSiteWriter.write(
        widget.projectPath,
        BrandHubPanel.siteInputOf(id),
      ),
    );
    if (r == null) return;
    var note = _t.bhSiteAt(_sitePath);
    if (r.skipped.isNotEmpty) {
      note += _t.bhSkipped(r.skipped.join(', '));
    }
    _say(note);
  }

  static Future<String?> _pickWithSystem(BrandAssetKind kind) async {
    final extensions = switch (kind) {
      BrandAssetKind.logo => const ['png', 'svg'],
      BrandAssetKind.graphic => const ['png', 'svg', 'jpg', 'jpeg', 'webp'],
      BrandAssetKind.font => const ['ttf', 'otf', 'woff', 'woff2'],
      BrandAssetKind.other => const <String>[],
    };
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: false,
    );
    return result?.files.singleOrNull?.path;
  }

  // ── Dropping ──────────────────────────────────────────────────────────

  /// What each file dropped on the page is, from its extension: a font, or
  /// an image that goes where it was dropped.
  Future<void> _drop(DropDoneDetails details, BrandAssetKind kind) async {
    setState(() => _dragging = null);
    if (_busy) return;
    final t = context.l10n;
    final added = <String>[];
    String? refused;
    for (final item in details.files) {
      if (item is DropItemDirectory || item.path.isEmpty) {
        refused = item.name;
        continue;
      }
      final rel = await _guard(
        () => BrandAssetsEditor.import(
          projectPath: widget.projectPath,
          sourcePath: item.path,
          kind: kind,
        ),
      );
      rel == null ? refused = item.name : added.add(rel);
    }
    if (!mounted) return;
    if (added.isNotEmpty) _reload();
    if (refused != null) {
      _say(t.bpDropRefused(refused), error: true);
    } else if (added.isNotEmpty) {
      _say(t.bhAdded(added.map((r) => r.split('/').last).join(', ')));
    }
  }

  Widget _dropZone(BrandAssetKind kind, Widget child) => DropTarget(
    onDragEntered: (_) => setState(() => _dragging = kind),
    onDragExited: (_) => setState(() => _dragging = null),
    onDragDone: (d) => _drop(d, kind),
    child: child,
  );

  // ── Building ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // The listing is read in place (a handful of files): an action changes
    // the list at once, with no loading frame to wait for. A write in
    // progress shows as a thin bar over the list.
    final parts = [
      if (_busy)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      if (_note != null)
        GlassNotice(
          key: const ValueKey('brand.note'),
          text: _note!,
          icon: _noteIsError ? AppIcons.warning : AppIcons.checkCircle,
          color: _noteIsError ? GlassInk.warn : GlassInk.done,
          margin: const EdgeInsets.only(bottom: 14),
          action: GlassIconButton(
            icon: AppIcons.close,
            tooltip: context.l10n.commonClose,
            size: 34,
            onPressed: () => setState(() => _note = null),
          ),
        ),
      if (widget.parts.contains(BrandHubPart.logos)) _logos(),
      if (widget.parts.contains(BrandHubPart.graphics)) _graphics(),
      if (widget.parts.contains(BrandHubPart.fonts)) _fonts(),
      if (widget.parts.contains(BrandHubPart.site)) _site(),
      if (widget.parts.contains(BrandHubPart.video))
        NullMotionPanel(service: _nullMotion),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: parts,
    );
  }

  Widget _logos() => _dropZone(
    BrandAssetKind.logo,
    GlassSection(
      key: const ValueKey('brand.add.logo'),
      title: context.l10n.bhLogos,
      icon: AppIcons.brand,
      count: _assets.logos.isEmpty ? null : '${_assets.logos.length}',
      hint: _assets.logos.isEmpty
          ? context.l10n.bhNoLogos
          : context.l10n.bhLogosHint,
      tone: _dragging == BrandAssetKind.logo ? KitTone.going : null,
      child: BrandAssetGrid(
        projectPath: widget.projectPath,
        files: [
          // The project's own first.
          ?_assets.primaryLogo,
          for (final f in _assets.logos)
            if (f != _assets.primaryLogo) f,
        ],
        sizes: _sizes,
        primary: _assets.primaryLogo,
        addLabel: context.l10n.bhAddLogo,
        onAdd: _busy ? null : () => _add(BrandAssetKind.logo),
        onOpen: (rel) => _openAsset(rel, BrandAssetKind.logo),
        onDelete: _delete,
        onMakePrimary: _makePrimary,
      ),
    ),
  );

  /// Over this many the gallery opens on the first ones.
  static const _fewGraphics = 12;

  Widget _graphics() {
    final t = context.l10n;
    final all = _assets.graphics;
    final byShape = <BrandImageShape, List<String>>{};
    for (final f in all) {
      if (_sizes[f] case final s?) {
        byShape
            .putIfAbsent(BrandImageShape.of(s.width, s.height), () => [])
            .add(f);
      }
    }
    // A shape whose last picture was removed filters nothing any more.
    final shape = byShape.containsKey(_shape) ? _shape : null;
    final chosen = shape == null ? all : byShape[shape]!;
    final cut = !_allGraphics && chosen.length > _fewGraphics;
    return _dropZone(
      BrandAssetKind.graphic,
      GlassSection(
        key: const ValueKey('brand.add.graphic'),
        title: t.bhGraphics,
        icon: AppIcons.fileImage,
        count: all.isEmpty ? null : '${all.length}',
        hint: all.isEmpty ? t.bhNoGraphics : t.bhGraphicsHint,
        tone: _dragging == BrandAssetKind.graphic ? KitTone.going : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // One shape alone leaves nothing to filter.
            if (byShape.length > 1) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, count) in [
                    (null, all.length),
                    for (final s in BrandImageShape.values)
                      if (byShape[s] case final f?) (s, f.length),
                  ])
                    ChoiceChip(
                      key: ValueKey('brand.shape.${value?.name ?? 'all'}'),
                      label: _chipLabel(
                        '${t.bpShape(value?.name ?? 'all')} $count',
                      ),
                      selected: shape == value,
                      onSelected: (_) => setState(() => _shape = value),
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            BrandAssetGrid(
              projectPath: widget.projectPath,
              files: cut ? chosen.take(_fewGraphics).toList() : chosen,
              sizes: _sizes,
              cover: true,
              side: 164,
              addLabel: t.bhAddGraphic,
              onAdd: _busy ? null : () => _add(BrandAssetKind.graphic),
              onOpen: (rel) => _openAsset(rel, BrandAssetKind.graphic),
              onDelete: _delete,
            ),
            if (cut) ...[
              const SizedBox(height: 14),
              GlassButton(
                key: const ValueKey('brand.graphics.all'),
                label: t.bpShowAll(chosen.length),
                icon: AppIcons.layoutGrid,
                expand: true,
                onPressed: () => setState(() => _allGraphics = true),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The three roles first (which family, where it comes from, how it
  /// looks), then the files that are uploaded.
  Widget _fonts() {
    final t = context.l10n;
    final used = {for (final r in FontRole.values) ?_roles.of(r)?.file};
    return _dropZone(
      BrandAssetKind.font,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final role in FontRole.values) _roleCard(role),
          GlassSection(
            key: const ValueKey('brand.add.font'),
            title: t.bhUploadedFiles,
            icon: AppIcons.file,
            count: _assets.fonts.isEmpty ? null : '${_assets.fonts.length}',
            hint: _assets.fonts.isEmpty ? t.bhNoFonts : t.bhFontsHint,
            tone: _dragging == BrandAssetKind.font ? KitTone.going : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final rel in _assets.fonts)
                  GlassTile(
                    icon: AppIcons.textSize,
                    title: rel.split('/').last,
                    subtitle: used.contains(rel)
                        ? t.bpFontUsed(
                            [
                              for (final r in FontRole.values)
                                if (_roles.of(r)?.file == rel)
                                  t.bhFontRole(r.name),
                            ].join(', '),
                          )
                        : t.bpFontUnused,
                    onTap: () => _openAsset(rel, BrandAssetKind.font),
                    trailing: PopupMenuButton<VoidCallback>(
                      key: ValueKey('asset.menu.$rel'),
                      tooltip: t.bhActions,
                      icon: Icon(AppIcons.moreHorizontal, size: 18),
                      onSelected: (go) => go(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: () => _delete(rel),
                          child: Text(t.bhDeleteEllipsis),
                        ),
                      ],
                    ),
                  ),
                GlassButton(
                  label: t.bhAddFont,
                  icon: AppIcons.add,
                  expand: true,
                  onPressed: _busy ? null : () => _add(BrandAssetKind.font),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipLabel(String text) =>
      Text(text, style: Theme.of(context).textTheme.labelLarge);

  /// A role of the text: the family, where it comes from in three buttons,
  /// and how it looks big and small.
  Widget _roleCard(FontRole role) {
    final t = context.l10n;
    final font = _roles.of(role);
    // The kit's family, else the one the role was given when it was set.
    final family = _familyOf(role) ?? font?.family;
    final field = widget.fontField;
    return GlassSection(
      key: ValueKey('role.row.${role.name}'),
      title: t.bhFontRole(role.name),
      icon: role == FontRole.mono ? AppIcons.code : AppIcons.textSize,
      hint: field == null ? family ?? t.bhNameInKit : t.bpRoleHint(role.name),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (field != null) ...[
            // The field's own label stands over its border.
            const SizedBox(height: 8),
            field(role),
            const SizedBox(height: 12),
          ],
          Wrap(
            key: ValueKey('role.${role.name}'),
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final source in FontSource.values)
                Tooltip(
                  message: font?.source == source ? t.bpSourceOff : '',
                  child: ChoiceChip(
                    key: ValueKey('role.${role.name}.${source.name}'),
                    label: _chipLabel(switch (source) {
                      FontSource.google => 'Google Fonts',
                      FontSource.system => t.bhSystem,
                      FontSource.uploaded => t.bpSourceFile,
                    }),
                    selected: font?.source == source,
                    onSelected: _busy
                        ? null
                        : (on) => !on
                              ? _setRole(role, null)
                              : source == FontSource.uploaded
                              ? _uploadFor(role)
                              : _setRole(
                                  role,
                                  BrandFont(
                                    family: family ?? role.label,
                                    source: source,
                                  ),
                                ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (font == null && family == null)
            Text(
              t.bhPickSource,
              style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
            )
          else
            BrandFontPreview(
              family: family!,
              source: font?.source ?? FontSource.system,
              mono: role == FontRole.mono,
              file: font?.file == null
                  ? null
                  : BrandAssets.fileIn(widget.projectPath, font!.file!),
            ),
        ],
      ),
    );
  }

  /// The hub's own action: the site, made from the identity.
  Widget _site() {
    final t = context.l10n;
    final built = File(_sitePath).existsSync();
    return GlassSection(
      title: t.bhSiteCaps,
      icon: AppIcons.typeWeb,
      hint: t.bhSiteHint,
      child: _identity == null
          ? Row(
              children: [
                Expanded(
                  child: Text(
                    _missingIdentityLine(),
                    key: const ValueKey('brand.identity.state'),
                  ),
                ),
                if (widget.onShowIdentity != null)
                  GlassButton(
                    key: const ValueKey('brand.identity.show'),
                    onPressed: widget.onShowIdentity,
                    label: t.bpCreate,
                  ),
              ],
            )
          : Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                GlassButton(
                  key: const ValueKey('brand.site'),
                  label: built ? t.bpSiteAgain : t.bhBuildSite,
                  icon: built ? AppIcons.refresh : AppIcons.sparkles,
                  onPressed: _busy ? null : _buildSite,
                ),
                if (built)
                  GlassButton(
                    key: const ValueKey('brand.site.open'),
                    label: t.nmOpenBrowser,
                    icon: AppIcons.externalLink,
                    onPressed: () => openWithSystem(_sitePath),
                  ),
              ],
            ),
    );
  }

  String get _sitePath =>
      p.join(widget.projectPath, BrandSite.folder, 'index.html');

  /// Why there is no identity to make the site with, in one sentence per
  /// state: a link that nothing reads through, a file that does not read, or
  /// none yet.
  String _missingIdentityLine() {
    final reason = const ProjectIdentityStore().corruptReason(
      widget.projectPath,
    );
    if (reason == ProjectIdentityStore.linkReason) {
      return context.l10n.bhIdentityLink;
    }
    if (reason != null) return context.l10n.bhIdentityUnreadable(reason);
    return context.l10n.bhNoIdentity;
  }
}
