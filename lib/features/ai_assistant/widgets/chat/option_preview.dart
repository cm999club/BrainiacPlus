import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/interaction.dart';

/// Un pezzo di uno schema: un riquadro di una riga.
sealed class WireBlock {
  const WireBlock();
}

/// Un'immagine (segnaposto con l'icona), con una didascalia facoltativa.
class WireImage extends WireBlock {
  final String? caption;
  const WireImage([this.caption]);
}

/// Un pulsante.
class WireButton extends WireBlock {
  final String label;
  const WireButton(this.label);
}

/// Un riquadro di testo: la prima riga in grassetto, le altre sotto.
class WireText extends WireBlock {
  final List<String> lines;
  const WireText(this.lines);
}

/// Un riquadro che è una scheda: immagine in alto e testo sotto.
class WireCard extends WireBlock {
  final List<String> lines;
  const WireCard(this.lines);
}

/// Una riga dello schema.
sealed class WireRow {
  const WireRow();
}

class WireHeading extends WireRow {
  final String text;
  const WireHeading(this.text);
}

class WireDivider extends WireRow {
  const WireDivider();
}

class WireParagraph extends WireRow {
  final String text;
  const WireParagraph(this.text);
}

class WireBlocks extends WireRow {
  final List<WireBlock> blocks;
  const WireBlocks(this.blocks);
}

final _block = RegExp(r'\[([^\[\]]*)\]');
const _imageWords = {'img', 'image', 'immagine', 'foto', 'photo', 'video'};

/// Lo schema di un'anteprima scritta così (una riga dello schermo per
/// riga):
///
/// ```text
/// # Prodotti
/// [img | Lampada | € 24] [img | Sgabello | € 31]
/// [btn: Aggiungi al carrello]
/// ---
/// Testo libero.
/// ```
///
/// `[img]` è un'immagine, `[img | Nome | € 24]` una scheda, `[btn: X]` un
/// pulsante, `[Nome | riga]` un riquadro di testo; `#` un titolo, `---` una
/// linea. Null quando il testo non è uno schema (codice, una bozza): allora
/// si mostra com'è.
List<WireRow>? parseWireframe(String text) {
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return null;
  var blockLines = 0;
  final rows = <WireRow>[];
  for (final line in lines) {
    if (line.startsWith('#')) {
      rows.add(WireHeading(line.replaceFirst(RegExp(r'^#+\s*'), '')));
      continue;
    }
    if (RegExp(r'^[-─=]{3,}$').hasMatch(line)) {
      rows.add(const WireDivider());
      continue;
    }
    final matches = _block.allMatches(line).toList();
    final outside = line.replaceAll(_block, '').trim();
    if (matches.isNotEmpty && outside.isEmpty) {
      blockLines++;
      rows.add(WireBlocks([for (final m in matches) _blockOf(m.group(1)!)]));
      continue;
    }
    rows.add(WireParagraph(line));
  }
  // Uno schema ha almeno una riga di riquadri, e i riquadri sono la
  // maggior parte delle righe che non sono titoli o linee.
  final body = rows.where((r) => r is WireBlocks || r is WireParagraph).length;
  if (blockLines == 0 || blockLines * 2 < body) return null;
  return rows;
}

WireBlock _blockOf(String inner) {
  final raw = inner.trim();
  final button = RegExp(
    r'^(btn|button|pulsante)\s*:\s*(.*)$',
    caseSensitive: false,
  ).firstMatch(raw);
  if (button != null) return WireButton(button.group(2)!.trim());
  final parts = [
    for (final p in raw.split('|'))
      if (p.trim().isNotEmpty) p.trim(),
  ];
  if (parts.isEmpty) return const WireText(['']);
  final first = parts.first.toLowerCase();
  final image = _imageWords.contains(first.split(RegExp(r'[\s:]')).first);
  if (image && parts.length == 1) {
    final caption = parts.first.contains(':')
        ? parts.first.split(':').skip(1).join(':').trim()
        : null;
    return WireImage(caption == null || caption.isEmpty ? null : caption);
  }
  if (image) return WireCard(parts.skip(1).toList());
  return WireText(parts);
}

/// Lo schema disegnato: un finto schermo coi suoi riquadri.
class WireframeView extends StatelessWidget {
  final List<WireRow> rows;

  /// Più piccolo e senza testi lunghi: la miniatura accanto all'opzione.
  final bool thumb;

  const WireframeView({super.key, required this.rows, this.thumb = false});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final r in rows)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: _row(r)),
    ],
  );

  Widget _row(WireRow row) => switch (row) {
    WireHeading(:final text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    ),
    WireDivider() => Container(
      height: 1,
      color: Colors.white.withValues(alpha: 0.15),
    ),
    WireParagraph(:final text) => Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.65),
        fontSize: 12,
      ),
    ),
    WireBlocks(:final blocks) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < blocks.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              // Un'immagine accanto a del testo è una miniatura: stretta.
              flex: blocks[i] is WireImage && blocks.any((b) => b is! WireImage)
                  ? 1
                  : 3,
              child: _block(blocks[i]),
            ),
          ],
        ],
      ),
    ),
  };

  Widget _block(WireBlock block) => switch (block) {
    WireImage(:final caption) => _ImageSlot(caption: caption, height: 70),
    WireButton(:final label) => Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: HudTheme.accent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    WireText(:final lines) => _Box(child: _lines(lines)),
    WireCard(:final lines) => _Box(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _ImageSlot(height: 64, flat: true),
          if (lines.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8), child: _lines(lines)),
        ],
      ),
    ),
  };

  Widget _lines(List<String> lines) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < lines.length; i++)
        Text(
          lines[i],
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: i == 0 ? 0.95 : 0.6),
            fontSize: i == 0 ? 12.5 : 11.5,
            fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
    ],
  );
}

class _Box extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;

  const _Box({required this.child, this.padding = const EdgeInsets.all(8)});

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
    ),
    child: child,
  );
}

class _ImageSlot extends StatelessWidget {
  final String? caption;
  final double height;
  final bool flat;

  const _ImageSlot({this.caption, required this.height, this.flat = false});

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: flat ? null : BorderRadius.circular(8),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          HudTheme.violet.withValues(alpha: 0.55),
          HudTheme.accent.withValues(alpha: 0.35),
        ],
      ),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.image_outlined,
          size: 20,
          color: Colors.white.withValues(alpha: 0.75),
        ),
        if (caption != null)
          Text(
            caption!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.8),
              fontSize: 11,
            ),
          ),
      ],
    ),
  );
}

/// La miniatura dell'anteprima accanto a un'opzione: lo schema in piccolo,
/// o righe di codice stilizzate.
class PreviewThumb extends StatelessWidget {
  final String preview;
  final bool selected;

  const PreviewThumb({super.key, required this.preview, this.selected = false});

  static const width = 84.0;
  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final wire = parseWireframe(preview);
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF14112A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected
              ? HudTheme.violetSoft
              : Colors.white.withValues(alpha: 0.18),
        ),
      ),
      child: wire == null
          ? _codeLines()
          : FittedBox(
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 360,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: WireframeView(rows: wire, thumb: true),
                ),
              ),
            ),
    );
  }

  /// Il codice in miniatura: barre colorate al posto delle righe.
  Widget _codeLines() {
    final lines = preview.split('\n').take(6).toList();
    const colors = [HudTheme.violetSoft, HudTheme.amber, HudTheme.ok];
    return Padding(
      padding: const EdgeInsets.all(7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: EdgeInsets.only(
                bottom: 3,
                left:
                    (lines[i].length - lines[i].trimLeft().length)
                        .clamp(0, 8)
                        .toDouble() *
                    2,
              ),
              child: Container(
                height: 4,
                width: (lines[i].trim().length * 2.2).clamp(8, 60).toDouble(),
                decoration: BoxDecoration(
                  color: colors[i % colors.length].withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// L'anteprima grande di un'opzione: un finto schermo (o un editor, per il
/// codice) col nome della scelta in testa.
class OptionPreviewPane extends StatelessWidget {
  final InteractionOption option;
  final int number;

  const OptionPreviewPane({
    super.key,
    required this.option,
    required this.number,
  });

  @override
  Widget build(BuildContext context) {
    final preview = option.preview;
    final wire = preview == null ? null : parseWireframe(preview);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF14112A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.violetSoft.withValues(alpha: 0.4)),
        boxShadow: [
          BoxShadow(
            color: HudTheme.violet.withValues(alpha: 0.18),
            blurRadius: 20,
            spreadRadius: -6,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _titleBar(context, code: preview != null && wire == null),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                child: KeyedSubtree(
                  key: ValueKey(option.label),
                  child: preview == null
                      ? Text(
                          context.l10n.interactionNoPreview,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                          ),
                        )
                      : wire != null
                      ? WireframeView(rows: wire)
                      : _code(preview),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// La barra in testa: i tre pallini di una finestra, «Anteprima», il
  /// numero e il nome della scelta, la stella se è la consigliata.
  Widget _titleBar(BuildContext context, {required bool code}) => Container(
    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
    color: Colors.white.withValues(alpha: 0.05),
    child: Row(
      children: [
        for (final c in const [
          Color(0xFFFF5F57),
          Color(0xFFFEBC2E),
          Color(0xFF28C840),
        ])
          Container(
            width: 9,
            height: 9,
            margin: const EdgeInsets.only(right: 5),
            decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          ),
        const SizedBox(width: 6),
        Icon(
          code ? Icons.code_rounded : Icons.visibility_outlined,
          size: 14,
          color: HudTheme.violetSoft,
        ),
        const SizedBox(width: 5),
        Text(
          context.l10n.interactionPreview,
          style: const TextStyle(
            color: HudTheme.violetSoft,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '$number · ${option.label}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12,
            ),
          ),
        ),
        if (option.recommended)
          const Icon(Icons.star_rounded, size: 15, color: HudTheme.ok),
      ],
    ),
  );

  /// Il codice con i numeri di riga, come nell'editor.
  Widget _code(String text) {
    final lines = text.split('\n');
    const style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 12.5,
      height: 1.5,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < lines.length; i++)
              Text(
                '${i + 1}',
                style: style.copyWith(
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SelectableText(
            text,
            style: style.copyWith(color: Colors.white),
          ),
        ),
      ],
    );
  }
}
