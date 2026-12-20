import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_font_roles.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../hud/hud_theme.dart';
import 'brand_font_preview.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Cosa ha scelto l'utente nel dettaglio di un file del brand. Ogni campo
/// vale solo se è impostato; chiudendo senza scegliere niente, il dialogo dà
/// null.
class BrandAssetChoice {
  final bool makePrimary;
  final bool delete;

  /// Un file nuovo al posto di questo: il ruolo (logo principale, font di un
  /// ruolo) passa al file nuovo.
  final bool replace;

  /// Per un font: il ruolo a cui assegnarlo.
  final FontRole? role;

  const BrandAssetChoice({
    this.makePrimary = false,
    this.delete = false,
    this.replace = false,
    this.role,
  });
}

/// Il dettaglio di un file del brand: l'anteprima, i dati del file, e le
/// azioni che hanno senso per il suo tipo. Sul guscio condiviso.
Future<BrandAssetChoice?> showBrandAssetDialog(
  BuildContext context, {
  required String projectPath,
  required String rel,
  required BrandAssetKind kind,
  required bool isPrimary,
  String? fontFamily,
}) => showRoomDialog<BrandAssetChoice>(
  context,
  builder: (_) => _BrandAssetDialog(
    projectPath: projectPath,
    rel: rel,
    kind: kind,
    isPrimary: isPrimary,
    fontFamily: fontFamily,
  ),
);

class _BrandAssetDialog extends StatelessWidget {
  final String projectPath;
  final String rel;
  final BrandAssetKind kind;
  final bool isPrimary;
  final String? fontFamily;

  const _BrandAssetDialog({
    required this.projectPath,
    required this.rel,
    required this.kind,
    required this.isPrimary,
    this.fontFamily,
  });

  String get _name => rel.split('/').last;

  String get _folder => rel.substring(0, rel.length - _name.length - 1);

  /// I byte del file, o null se non c'è: il dettaglio lo dice, non crasha.
  int? get _bytes {
    final f = File(BrandAssets.fileIn(projectPath, rel));
    return f.existsSync() ? f.lengthSync() : null;
  }

  static String sizeOf(int bytes) => bytes < 1024
      ? '$bytes B'
      : bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  /// Il tipo del file nella lingua dell'interfaccia, per la scheda dei dati.
  static String _kindLabel(BuildContext context, BrandAssetKind k) =>
      context.l10n.bhKind(k.name);

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final isFont = kind == BrandAssetKind.font;
    final isRaster = !rel.endsWith('.svg') && !isFont;
    final canMakePrimary = kind == BrandAssetKind.logo && !isPrimary;
    final isPrimaryLogo = kind == BrandAssetKind.logo && isPrimary;

    return RoomDialog(
      title: _name,
      subtitle: _folder,
      size: RoomDialogSize.regular,
      cancel: RoomAction(
        key: const ValueKey('brandAsset.close'),
        label: context.l10n.commonClose,
        tone: RoomActionTone.plain,
        onPressed: () => Navigator.of(context).pop(),
      ),
      body: [
        _preview(context, isFont: isFont, isRaster: isRaster),
        const SizedBox(height: 14),
        _facts(context, bytes),
        if (isPrimaryLogo) ...[
          const SizedBox(height: 12),
          _callout(context.l10n.bdPrimaryCallout),
        ],
        if (isFont) ...[
          const SizedBox(height: 16),
          const SizedBox(height: 4),
          _label(context.l10n.bhUseFor),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final role in FontRole.values)
                ActionChip(
                  key: ValueKey('brandAsset.role.${role.name}'),
                  label: Text(context.l10n.bhFontRole(role.name)),
                  onPressed: () =>
                      Navigator.of(context).pop(BrandAssetChoice(role: role)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _label(context.l10n.bdRoleHint, dim: true),
        ],
        const SizedBox(height: 16),
        const SizedBox(height: 12),
        if (canMakePrimary)
          _hint(Icons.star_outline, context.l10n.bdPrimaryHint),
        if (!isPrimaryLogo) ...[
          _hint(Icons.swap_horiz, context.l10n.bdReplaceHint),
          _hint(Icons.delete_outline, context.l10n.bdDeleteHint),
        ],
      ],
      leading: [
        if (canMakePrimary)
          RoomAction(
            key: const ValueKey('brandAsset.primary'),
            label: context.l10n.bhMakePrimary,
            tone: RoomActionTone.primary,
            onPressed: () => Navigator.of(
              context,
            ).pop(const BrandAssetChoice(makePrimary: true)),
          ),
        // The primary logo is a copy the identity record points at: only the
        // identity editor writes or removes it, so the record stays true.
        if (!isPrimaryLogo) ...[
          RoomAction(
            key: const ValueKey('brandAsset.replace'),
            label: context.l10n.bhReplace,
            tone: RoomActionTone.plain,
            onPressed: () => Navigator.of(
              context,
            ).pop(const BrandAssetChoice(replace: true)),
          ),
          RoomAction(
            key: const ValueKey('brandAsset.delete'),
            label: context.l10n.commonDelete,
            tone: RoomActionTone.dangerText,
            onPressed: () =>
                Navigator.of(context).pop(const BrandAssetChoice(delete: true)),
          ),
        ],
      ],
    );
  }

  Widget _preview(
    BuildContext context, {
    required bool isFont,
    required bool isRaster,
  }) {
    if (isFont) {
      return BrandFontPreview(
        family: fontFamily ?? _name,
        source: FontSource.uploaded,
        file: BrandAssets.fileIn(projectPath, rel),
      );
    }
    if (isRaster) {
      return Container(
        height: 240,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          // A checkerboard-free dark well: a transparent logo reads on it.
          color: Colors.black.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: Image.file(
          File(BrandAssets.fileIn(projectPath, rel)),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _unreadable(context),
        ),
      );
    }
    return Container(
      height: 120,
      width: double.infinity,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Text(
        context.l10n.bdSvg,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.75),
          fontSize: 12.5,
          height: 1.4,
        ),
      ),
    );
  }

  Widget _unreadable(BuildContext context) => Text(
    context.l10n.bdUnreadable,
    style: TextStyle(color: HudTheme.danger, fontSize: 13),
  );

  /// I dati del file come una scheda a righe: etichetta fissa, valore che va
  /// a capo (un percorso lungo sta su un telefono).
  Widget _facts(BuildContext context, int? bytes) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.035),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _fact(context.l10n.bdType, _kindLabel(context, kind)),
        _fact(
          context.l10n.bdSize,
          bytes == null ? context.l10n.bdMissing : sizeOf(bytes),
        ),
        _fact(context.l10n.bdPath, rel),
        if (isPrimary) _fact(context.l10n.bdRole, context.l10n.bdPrimaryLogo),
      ],
    ),
  );

  Widget _fact(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 104,
          child: Text(
            k.toUpperCase(),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 10,
              letterSpacing: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: Text(
            v,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  /// Un avviso in una scheda ambra: un'informazione che non è un'azione.
  Widget _callout(String text) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: HudTheme.amber.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: HudTheme.amber.withValues(alpha: 0.25)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, size: 16, color: HudTheme.amber),
        const SizedBox(width: 8),
        Expanded(child: _label(text)),
      ],
    ),
  );

  /// Una riga che dice cosa fa un'azione, prima dei pulsanti in fondo.
  Widget _hint(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: Colors.white.withValues(alpha: 0.6)),
        const SizedBox(width: 8),
        Expanded(child: _label(text)),
      ],
    ),
  );

  Widget _label(String text, {bool dim = false}) => Text(
    text,
    style: TextStyle(
      color: Colors.white.withValues(alpha: dim ? 0.6 : 0.8),
      fontSize: 12.5,
      height: 1.4,
    ),
  );
}
