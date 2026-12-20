import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_assets_editor.dart';
import '../../../../core/brand_hub/brand_assets_replacer.dart';
import '../../../../core/brand_hub/brand_assets_scanner.dart';
import '../../../../core/brand_hub/brand_font_roles.dart';
import '../../../../core/brand_hub/brand_site.dart';
import '../../../../core/services/nullmotion/nullmotion_service.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../ai_assistant/services/project_identity_model.dart';
import '../../../ai_assistant/services/project_identity_store.dart';
import '../hud/hud_theme.dart';
import 'brand_asset_dialog.dart';
import 'brand_font_preview.dart';
import 'nullmotion_panel.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Sceglie un file da importare per il [kind] dato, o null se l'utente
/// annulla. Iniettata nei test; in app apre il selettore di sistema.
typedef BrandFilePick = Future<String?> Function(BrandAssetKind kind);

/// I file del brand di un progetto (piano 2026-11-15; dal 2026-12-19 la
/// scheda «File» del pannello Brand, accanto a «Identità»): loghi, grafiche
/// e font letti da `identity/`, con l'editing (aggiungi, logo principale,
/// elimina, tutti su richiesta dell'utente), da dove viene ogni font, la
/// generazione del sito locale e lo strumento NullMotion per le bozze video.
/// L'identità non si mostra né si modifica qui, e «Applica» sta nella scheda
/// Identità: una cosa, un posto.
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

  const BrandHubPanel({
    super.key,
    required this.projectPath,
    this.identity,
    this.nullMotion,
    this.pickFile,
    this.onChanged,
    this.onShowIdentity,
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

enum _AssetAction { primary, delete }

enum _RoleAction { google, system, uploaded, clear }

class _BrandHubPanelState extends State<BrandHubPanel> {
  late BrandAssets _assets;
  late BrandFontRoles _roles;
  late final NullMotionService _nullMotion;
  bool _busy = false;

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
    _assets = BrandAssetsScanner.scanNow(widget.projectPath);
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

  void _reload() {
    setState(() {
      _assets = BrandAssetsScanner.scanNow(widget.projectPath);
    });
    widget.onChanged?.call();
  }

  void _say(String text, {bool error = false}) => setState(() {
    _note = text;
    _noteIsError = error;
  });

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
    _say(_t.bhAdded(rel));
    _reload();
  }

  Future<void> _makePrimary(String rel) async {
    final ok = await _guard(() async {
      await BrandAssetsEditor.makePrimary(widget.projectPath, rel);
      return true;
    });
    if (ok == null) return;
    _say(_t.bhPrimaryIs(rel));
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
    var note = _t.bhSiteAt(
      '${widget.projectPath}/${BrandSite.folder}/index.html',
    );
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

  @override
  Widget build(BuildContext context) {
    final a = _assets;
    // The listing is read in place (a handful of files): an action changes
    // the list at once, with no loading frame to wait for. A write in
    // progress shows as a thin bar over the list.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        _section(
          context.l10n.bhLogos,
          key: const ValueKey('brand.add.logo'),
          addLabel: context.l10n.bhAddLogo,
          icon: Icons.hexagon_outlined,
          accent: HudTheme.indigo,
          description: context.l10n.bhLogosHint,
          kind: BrandAssetKind.logo,
          files: a.logos,
          empty: context.l10n.bhNoLogos,
          primary: a.primaryLogo,
        ),
        _section(
          context.l10n.bhGraphics,
          key: const ValueKey('brand.add.graphic'),
          addLabel: context.l10n.bhAddGraphic,
          icon: Icons.image_outlined,
          accent: HudTheme.amber,
          description: context.l10n.bhGraphicsHint,
          kind: BrandAssetKind.graphic,
          files: a.graphics,
          empty: context.l10n.bhNoGraphics,
        ),
        // One card for the fonts: the three roles first (which family, where
        // it comes from, how it looks), then the files that are uploaded.
        _section(
          context.l10n.bhFonts,
          key: const ValueKey('brand.add.font'),
          addLabel: context.l10n.bhAddFont,
          icon: Icons.font_download_outlined,
          accent: HudTheme.violetSoft,
          description: context.l10n.bhRoleFontsHint,
          kind: BrandAssetKind.font,
          files: a.fonts,
          empty: context.l10n.bhNoFonts,
          lead: _roleRows(),
        ),
        _footer(),
        if (_note != null) ...[
          const SizedBox(height: 10),
          _NoteLine(text: _note!, error: _noteIsError),
        ],
        const SizedBox(height: 12),
        NullMotionPanel(service: _nullMotion),
      ],
    );
  }

  /// The hub's own action: the site, made from the identity. «Applica» is
  /// the Identità tab's, beside «Salva».
  Widget _footer() => _BrandCard(
    icon: Icons.language,
    accent: HudTheme.accentGlow,
    title: context.l10n.bhSiteCaps,
    description: context.l10n.bhSiteHint,
    action: FilledButton.icon(
      key: const ValueKey('brand.site'),
      onPressed: _identity == null || _busy ? null : _buildSite,
      style: FilledButton.styleFrom(
        backgroundColor: HudTheme.accent,
        foregroundColor: Colors.white,
      ),
      icon: const Icon(Icons.auto_awesome_outlined, size: 16),
      label: Text(context.l10n.bhBuildSite),
    ),
    child: _identity != null
        ? const SizedBox.shrink()
        : Row(
            children: [
              Expanded(
                child: Text(
                  _missingIdentityLine(),
                  key: const ValueKey('brand.identity.state'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
              if (widget.onShowIdentity != null)
                TextButton(
                  key: const ValueKey('brand.identity.show'),
                  onPressed: widget.onShowIdentity,
                  child: Text(context.l10n.bhGoToIdentity),
                ),
            ],
          ),
  );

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
    if (reason != null) {
      return context.l10n.bhIdentityUnreadable(reason);
    }
    return context.l10n.bhNoIdentity;
  }

  /// Per ogni ruolo del testo (Titoli, Testo, Codice): la famiglia del kit, da
  /// dove viene il font, e un'anteprima. Si cambia la fonte dal menu.
  Widget _roleRows() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [for (final role in FontRole.values) _roleRow(role)],
  );

  Widget _roleRow(FontRole role) {
    final font = _roles.of(role);
    // The kit's family, else the one the role was given when it was set.
    final family = _familyOf(role) ?? font?.family;
    return Container(
      key: ValueKey('role.row.${role.name}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.bhRoleLine(
                    context.l10n.bhFontRole(role.name),
                    family ?? context.l10n.bhNameInKit,
                  ),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (font != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: _Pill(_sourceLabel(font.source).toUpperCase()),
                ),
              PopupMenuButton<_RoleAction>(
                key: ValueKey('role.${role.name}'),
                tooltip: context.l10n.bhRoleSourceTip,
                icon: Icon(
                  Icons.more_horiz,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                onSelected: (a) => switch (a) {
                  _RoleAction.google => _setRole(
                    role,
                    BrandFont(
                      family: family ?? role.label,
                      source: FontSource.google,
                    ),
                  ),
                  _RoleAction.system => _setRole(
                    role,
                    BrandFont(
                      family: family ?? role.label,
                      source: FontSource.system,
                    ),
                  ),
                  _RoleAction.uploaded => _uploadFor(role),
                  _RoleAction.clear => _setRole(role, null),
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _RoleAction.google,
                    child: Text('Google Fonts'),
                  ),
                  PopupMenuItem(
                    value: _RoleAction.system,
                    child: Text(context.l10n.bhSystem),
                  ),
                  PopupMenuItem(
                    value: _RoleAction.uploaded,
                    child: Text(context.l10n.bhUploaded),
                  ),
                  PopupMenuItem(
                    value: _RoleAction.clear,
                    child: Text(context.l10n.bhClear),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (font == null)
            Text(
              context.l10n.bhPickSource,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 12,
                height: 1.4,
              ),
            )
          else
            BrandFontPreview(
              family: font.family,
              source: font.source,
              file: font.file == null
                  ? null
                  : BrandAssets.fileIn(widget.projectPath, font.file!),
            ),
        ],
      ),
    );
  }

  /// Una sezione dell'hub: un'icona nel colore della sezione, il titolo, il
  /// conteggio, l'unica azione di aggiunta accanto, una riga che dice a cosa
  /// serve, e i file (o uno stato vuoto che spiega cosa fare).
  Widget _section(
    String title, {
    required Key key,
    required String addLabel,
    required IconData icon,
    required Color accent,
    required String description,
    required BrandAssetKind kind,
    required List<String> files,
    required String empty,
    String? primary,
    Widget? lead,
  }) => _BrandCard(
    key: key,
    icon: icon,
    accent: accent,
    title: title,
    count: files.isEmpty ? null : files.length,
    description: description,
    action: OutlinedButton.icon(
      onPressed: _busy ? null : () => _add(kind),
      icon: const Icon(Icons.add, size: 15),
      label: Text(addLabel),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?lead,
        if (lead != null && files.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: _SectionLabel(
              context.l10n.bhUploadedFiles,
              accent: HudTheme.violetSoft,
            ),
          ),
        if (files.isEmpty)
          _EmptyState(text: empty)
        else
          for (final f in files)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _tile(f, kind: kind, primary: primary),
            ),
      ],
    ),
  );

  /// L'anteprima quadrata di un file: l'immagine per i raster (il logo intero,
  /// la grafica ritagliata), un'icona per l'SVG (l'immagine di Flutter non lo
  /// disegna) e per i font.
  Widget _preview(String rel, BrandAssetKind kind) {
    const size = 56.0;
    final ext = rel.split('.').last.toLowerCase();
    final raster = const {'png', 'jpg', 'jpeg', 'webp'}.contains(ext);
    final box = BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(8),
    );
    if (raster && kind != BrandAssetKind.font) {
      return Container(
        key: ValueKey('asset.thumb.$rel'),
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: box,
        child: Image.file(
          File(BrandAssets.fileIn(widget.projectPath, rel)),
          width: size,
          height: size,
          fit: kind == BrandAssetKind.logo ? BoxFit.contain : BoxFit.cover,
          errorBuilder: (_, _, _) =>
              const Icon(Icons.broken_image_outlined, size: 20),
        ),
      );
    }
    return Container(
      key: ValueKey('asset.thumb.$rel'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: box,
      child: Icon(
        kind == BrandAssetKind.font
            ? Icons.font_download_outlined
            : Icons.draw_outlined,
        size: 22,
        color: Colors.white.withValues(alpha: 0.75),
      ),
    );
  }

  /// Una riga del brand, con l'anteprima: il nome e la cartella, lo stato
  /// («PRINCIPALE») e il menu delle azioni. Il tocco sull'anteprima o sul nome
  /// apre il dettaglio del file.
  Widget _tile(String rel, {required BrandAssetKind kind, String? primary}) {
    final isPrimary = rel == primary;
    final name = rel.split('/').last;
    final folder = rel.substring(0, rel.length - name.length - 1);
    final canMakePrimary = kind == BrandAssetKind.logo && !isPrimary;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isPrimary
              ? HudTheme.accent.withValues(alpha: 0.6)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openAsset(rel, kind),
              child: Row(
                children: [
                  _preview(rel, kind),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: rel,
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          folder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 11,
                          ),
                        ),
                        if (isPrimary) ...[
                          const SizedBox(height: 4),
                          _Pill(
                            context.l10n.bhPrimaryCaps,
                            accent: HudTheme.accent,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<_AssetAction>(
            key: ValueKey('asset.menu.$rel'),
            tooltip: context.l10n.bhActions,
            icon: Icon(
              Icons.more_horiz,
              size: 18,
              color: Colors.white.withValues(alpha: 0.7),
            ),
            onSelected: (a) => switch (a) {
              _AssetAction.primary => _makePrimary(rel),
              _AssetAction.delete => _delete(rel),
            },
            itemBuilder: (context) => [
              if (canMakePrimary)
                PopupMenuItem(
                  value: _AssetAction.primary,
                  child: Text(context.l10n.bhMakePrimary),
                ),
              PopupMenuItem(
                value: _AssetAction.delete,
                child: Text(context.l10n.bhDeleteEllipsis),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Una scheda dell'hub: sfondo appena rialzato, un'intestazione con l'icona
/// nel colore della sezione, il titolo, il conteggio e l'azione accanto (va a
/// capo su un telefono), una riga di descrizione e il contenuto.
class _BrandCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String description;
  final int? count;
  final Widget child;
  final Widget? action;

  const _BrandCard({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
    required this.child,
    this.count,
    this.action,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.035),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 15, color: accent),
                ),
                const SizedBox(width: 8),
                _SectionLabel(title, accent: accent),
                if (count != null) ...[
                  const SizedBox(width: 8),
                  _Pill('$count', accent: accent),
                ],
              ],
            ),
            ?action,
          ],
        ),
        const SizedBox(height: 6),
        Text(
          description,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

/// L'intestazione in maiuscolo di una scheda o di un blocco.
class _SectionLabel extends StatelessWidget {
  final String text;
  final Color accent;

  const _SectionLabel(this.text, {required this.accent});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: Colors.white.withValues(alpha: 0.92),
      fontSize: 11.5,
      letterSpacing: 1.5,
      fontWeight: FontWeight.w700,
    ),
  );
}

/// Un'etichetta piccola e colorata: lo stato di un file o un conteggio.
class _Pill extends StatelessWidget {
  final String text;
  final Color accent;

  const _Pill(this.text, {this.accent = HudTheme.violetSoft});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: accent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: accent,
        fontSize: 10,
        letterSpacing: 1.1,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// Lo stato vuoto di una sezione: una riga che dice cosa fare.
class _EmptyState extends StatelessWidget {
  final String text;

  const _EmptyState({required this.text});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.03),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.add_circle_outline,
          size: 16,
          color: Colors.white.withValues(alpha: 0.55),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

/// La riga dell'ultimo esito: verde-neutra se va bene, ambra se è un errore.
class _NoteLine extends StatelessWidget {
  final String text;
  final bool error;

  const _NoteLine({required this.text, required this.error});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: (error ? HudTheme.danger : HudTheme.ok).withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.9),
        fontSize: 12.5,
        height: 1.4,
      ),
    ),
  );
}
