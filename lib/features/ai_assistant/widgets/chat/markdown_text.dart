import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/widgets/bar/rail_frame.dart';
import '../../../../core/widgets/bar/island_bar.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../artifacts/artifact_card.dart';
import '../../artifacts/chat_artifact.dart';
import 'code_highlight.dart';
import 'horizontal_scroll_area.dart';
import 'markdown_blocks.dart';

/// A chat reply rendered as Markdown: what the model wrote as `**bold**`,
/// lists and fenced code reads as bold, lists and code — not as asterisks
/// and backticks. Selectable as a whole, like any assistant's answer.
class MarkdownText extends StatelessWidget {
  final String data;
  final Color color;
  final double fontSize;

  /// Falso dentro un artefatto aperto: un `<artifact>` scritto nel suo
  /// documento resta testo, non apre una card dentro la card.
  final bool artifacts;

  /// Il primo paragrafo, se è breve, si scrive più grande: è la risposta,
  /// il resto la spiega.
  final bool lead;

  /// Oltre, il primo paragrafo è già la spiegazione.
  static const maxLeadChars = 220;

  const MarkdownText(
    this.data, {
    super.key,
    this.color = Colors.white,
    this.fontSize = 15,
    this.artifacts = true,
    this.lead = false,
  });

  @override
  Widget build(BuildContext context) {
    final segments = artifacts
        ? splitArtifacts(data)
        : <ReplySegment>[TextSegment(data)];
    final children = <Widget>[];
    for (final segment in segments) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 12));
      switch (segment) {
        case TextSegment(:final text):
          final blocks = parseMarkdownBlocks(text);
          for (var i = 0; i < blocks.length; i++) {
            if (i > 0) {
              children.add(
                SizedBox(height: _gapBefore(blocks[i], blocks[i - 1])),
              );
            }
            final leads =
                lead &&
                children.isEmpty &&
                blocks[i].kind == MdBlockKind.paragraph &&
                blocks[i].text.length <= maxLeadChars;
            children.add(
              leads
                  ? Text.rich(
                      _inline(blocks[i].text),
                      style: _base.copyWith(
                        fontSize: fontSize + 3,
                        height: 1.4,
                        fontWeight: FontWeight.w500,
                      ),
                    )
                  : _block(context, blocks[i]),
            );
          }
        case ArtifactSegment(:final artifact):
          children.add(ArtifactCard(artifact: artifact));
      }
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  /// List items sit close together; a heading sits close to what it
  /// introduces and far from what came before; everything else breathes.
  double _gapBefore(MdBlock block, MdBlock previous) {
    final listy = {MdBlockKind.bullet, MdBlockKind.numbered};
    if (listy.contains(block.kind) && listy.contains(previous.kind)) return 4;
    if (block.kind == MdBlockKind.heading) return 18;
    if (previous.kind == MdBlockKind.heading) return 6;
    return 10;
  }

  TextStyle get _base =>
      TextStyle(color: color, fontSize: fontSize, height: 1.5);

  Widget _block(BuildContext context, MdBlock block) {
    switch (block.kind) {
      case MdBlockKind.heading:
        final size = switch (block.level) {
          1 => fontSize + 5,
          2 => fontSize + 3,
          _ => fontSize + 1,
        };
        final heading = Text.rich(
          _inline(block.text),
          style: _base.copyWith(
            fontSize: size,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: block.level == 3 ? HudTheme.violetSoft : null,
          ),
        );
        // I titoli grandi hanno una riga sotto: in una risposta lunga
        // dicono dove comincia una parte, come in una pagina.
        if (block.level > 2) return heading;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
            ),
          ),
          child: heading,
        );
      case MdBlockKind.bullet:
      case MdBlockKind.numbered:
        final Widget marker;
        if (block.checked != null) {
          marker = Padding(
            padding: EdgeInsets.only(top: fontSize * 0.25),
            child: Icon(
              block.checked!
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              size: fontSize + 2,
              color: block.checked! ? HudTheme.ok : Colors.white54,
            ),
          );
        } else {
          marker = Text(
            block.kind == MdBlockKind.bullet
                ? (block.depth == 0 ? '•' : '◦')
                : '${block.level}.',
            softWrap: false,
            style: _base.copyWith(
              color: block.depth == 0 ? HudTheme.accent : HudTheme.violetSoft,
              fontWeight: FontWeight.w600,
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.only(left: 20.0 * block.depth),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // «10.» e oltre non stanno in 26 px: il punto andava a
              // capo. La colonna si allarga con le cifre, mai a capo.
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 26),
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: marker,
                ),
              ),
              Expanded(
                child: Text.rich(
                  _inline(block.text),
                  style: block.checked == true
                      ? _base.copyWith(color: color.withValues(alpha: 0.6))
                      : _base,
                ),
              ),
            ],
          ),
        );
      case MdBlockKind.quote:
        final callout = _callouts[block.callout];
        if (callout != null) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: callout.$1.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border(left: BorderSide(color: callout.$1, width: 3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 10),
                  child: Icon(callout.$2, size: 18, color: callout.$1),
                ),
                Expanded(child: Text.rich(_inline(block.text), style: _base)),
              ],
            ),
          );
        }
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: HudTheme.indigo.withValues(alpha: 0.7),
                width: 3,
              ),
            ),
          ),
          child: Text.rich(
            _inline(block.text),
            style: _base.copyWith(color: color.withValues(alpha: 0.75)),
          ),
        );
      case MdBlockKind.rule:
        return Divider(color: Colors.white.withValues(alpha: 0.15));
      case MdBlockKind.code:
        return _CodeBlock(code: block.text, language: block.language);
      case MdBlockKind.table:
        return _Table(rows: block.rows, base: _base, inline: _inline);
      case MdBlockKind.paragraph:
        return Text.rich(_inline(block.text), style: _base);
    }
  }

  TextSpan _inline(String text) {
    return TextSpan(
      children: [
        for (final span in parseInline(text))
          switch (span.style) {
            MdSpanStyle.plain => TextSpan(text: span.text),
            // Dentro un grassetto può esserci altro: «**`endMatch` chiude**».
            MdSpanStyle.bold => TextSpan(
              style: const TextStyle(fontWeight: FontWeight.w700),
              children: [_inline(span.text)],
            ),
            MdSpanStyle.italic => TextSpan(
              text: span.text,
              style: const TextStyle(fontStyle: FontStyle.italic),
            ),
            MdSpanStyle.strike => TextSpan(
              text: span.text,
              style: TextStyle(
                decoration: TextDecoration.lineThrough,
                color: color.withValues(alpha: 0.6),
              ),
            ),
            MdSpanStyle.code => TextSpan(
              text: span.text,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: fontSize - 1.5,
                color: HudTheme.accentGlow,
                backgroundColor: Colors.white.withValues(alpha: 0.07),
              ),
            ),
            MdSpanStyle.link => TextSpan(
              text: span.text,
              style: const TextStyle(
                color: HudTheme.accent,
                decoration: TextDecoration.underline,
              ),
              recognizer: TapGestureRecognizer()
                ..onTap = () => _open(span.url!),
            ),
          },
      ],
    );
  }

  static Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    // Only web links: a reply must not be able to launch file:// or
    // arbitrary schemes with one tap.
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// I riquadri `> [!NOTE]` e simili: colore e icona.
const _callouts = <String?, (Color, IconData)>{
  'note': (HudTheme.indigo, Icons.info_outline_rounded),
  'tip': (HudTheme.ok, Icons.lightbulb_outline_rounded),
  'important': (HudTheme.violetSoft, Icons.priority_high_rounded),
  'warning': (HudTheme.amber, Icons.warning_amber_rounded),
  'caution': (HudTheme.danger, Icons.report_gmailerrorred_rounded),
};

/// I colori del codice: gli stessi del resto della stanza (anche
/// dell'editor dei file).
TextStyle? codeTokenStyle(CodeTokenKind kind) => switch (kind) {
  CodeTokenKind.plain => null,
  CodeTokenKind.comment => TextStyle(
    color: Colors.white.withValues(alpha: 0.55),
    fontStyle: FontStyle.italic,
  ),
  CodeTokenKind.string => const TextStyle(color: Color(0xFFA5E3A1)),
  CodeTokenKind.number => const TextStyle(color: HudTheme.accentGlow),
  CodeTokenKind.keyword => const TextStyle(color: HudTheme.violetSoft),
  CodeTokenKind.type => const TextStyle(color: Color(0xFF7DD3FC)),
  CodeTokenKind.tag => const TextStyle(color: Color(0xFFF9A8D4)),
};

/// [code] colorato per [language]: un linguaggio che non conosce resta
/// bianco. Lo usano i blocchi della chat e il sorgente degli artefatti.
TextSpan highlightedCode(String code, String? language) => TextSpan(
  children: [
    for (final t in highlightCode(code, language))
      TextSpan(text: t.text, style: codeTokenStyle(t.kind)),
  ],
);

/// A fenced code block: monospace, horizontally scrollable, with its
/// language and a copy button in its own header — next to the code it
/// copies, not somewhere under the message.
class _CodeBlock extends StatefulWidget {
  final String code;
  final String? language;

  const _CodeBlock({required this.code, this.language});

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  bool _copied = false;

  /// Un JSON su una riga sola (la risposta di uno strumento MCP) si legge
  /// indentato; «Copia» copia sempre quello che si vede.
  late final String _code = _prettyIfJson();
  late final String? _language =
      widget.language ?? (identical(_code, widget.code) ? null : 'json');

  String _prettyIfJson() {
    final lang = (widget.language ?? '').toLowerCase();
    if (lang.isNotEmpty && lang != 'json') return widget.code;
    return prettyJson(widget.code) ?? widget.code;
  }

  /// A file the agent read can be hundreds of lines: shown whole it pushed
  /// the rest of the conversation off screen. Long blocks start folded.
  static const foldAbove = 30;
  static const foldedLines = 12;
  late final int _lineCount = '\n'.allMatches(_code).length + 1;
  late bool _expanded = _lineCount <= foldAbove;

  String get _shown =>
      _expanded ? _code : _code.split('\n').take(foldedLines).join('\n');

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _code));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 2, 0),
            child: Row(
              children: [
                Text(
                  _language ?? context.l10n.mdCode,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _copy,
                  icon: Icon(
                    _copied ? Icons.check : Icons.copy_rounded,
                    size: 14,
                  ),
                  label: Text(
                    _copied
                        ? context.l10n.pcvCopied
                        : context.l10n.artifactCopy,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontFamily: AppTheme.fontFamily,
                    ),
                  ),
                ),
              ],
            ),
          ),
          HorizontalScrollArea(
            padding: EdgeInsets.fromLTRB(12, 0, 12, _expanded ? 12 : 4),
            child: Text.rich(
              highlightedCode(_shown, _language),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.45,
                color: Colors.white,
              ),
            ),
          ),
          if (_lineCount > foldAbove)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: TextButton.icon(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded ? Icons.unfold_less : Icons.unfold_more,
                  size: 16,
                ),
                label: Text(
                  _expanded
                      ? context.l10n.mdCollapse
                      : context.l10n.mdShowAll(_lineCount),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontFamily: AppTheme.fontFamily,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Una tabella del Markdown, disegnata a mano: il pubspec è bloccato,
/// quindi niente pacchetto.
///
/// Scorre in orizzontale invece di comprimere le colonne: a «elencali con
/// il linguaggio di ciascuno» la risposta ha percorsi lunghi, e una
/// colonna schiacciata a tre caratteri non è una tabella, è un indovinello.
/// Una colonna ha però un tetto, oltre il quale il testo va a capo: una
/// frase lunga non spinge le altre fuori dallo schermo. Dove lo spazio è
/// poco (un telefono) si apre anche a tutto schermo.
class _Table extends StatelessWidget {
  final List<List<String>> rows;
  final TextStyle base;
  final TextSpan Function(String) inline;

  const _Table({required this.rows, required this.base, required this.inline});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    // Una riga più corta dell'intestazione non fa saltare niente: le
    // celle mancanti restano vuote. Un modello le sbaglia spesso.
    final columns = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);

    // La misura dello schermo e non del posto: una bolla che chiede la
    // larghezza dei suoi figli non può contenere un LayoutBuilder.
    final width = MediaQuery.sizeOf(context).width;
    final phone = width < 600;
    final table = HorizontalScrollArea(
      child: _grid(columns, phone ? width * 0.55 : 420),
    );
    if (!phone || columns < 3) return table;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        table,
        TextButton.icon(
          key: const ValueKey('markdown.table.open'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  _TablePage(rows: rows.length - 1, child: _grid(columns, 320)),
            ),
          ),
          style: TextButton.styleFrom(
            foregroundColor: HudTheme.violetSoft,
            minimumSize: const Size(48, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          icon: const Icon(AppIcons.maximize2, size: 16),
          label: Text(context.l10n.tableOpen),
        ),
      ],
    );
  }

  /// La griglia; una colonna è larga al massimo [cap].
  Widget _grid(int columns, double cap) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Table(
      defaultColumnWidth: MinColumnWidth(
        const IntrinsicColumnWidth(),
        FixedColumnWidth(cap),
      ),
      border: TableBorder.symmetric(
        inside: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      children: [
        for (var r = 0; r < rows.length; r++)
          TableRow(
            decoration: r == 0
                ? BoxDecoration(color: Colors.white.withValues(alpha: 0.06))
                : null,
            children: [
              for (var c = 0; c < columns; c++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Text.rich(
                    inline(c < rows[r].length ? rows[r][c] : ''),
                    style: r == 0
                        ? base.copyWith(fontWeight: FontWeight.w700)
                        : base,
                  ),
                ),
            ],
          ),
      ],
    ),
  );
}

/// Una tabella a tutto schermo: si scorre nei due versi, e girando il
/// telefono ci sta di più.
class _TablePage extends StatelessWidget {
  const _TablePage({required this.rows, required this.child});

  final int rows;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.gradientDarkStart,
    // The Isola belongs to the computer: a phone keeps its own bar.
    appBar: BarHost.desktop
        ? null
        : AppBar(
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
            title: Text(context.l10n.ggrRows(rows)),
          ),
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (BarHost.desktop) IslandBar(title: context.l10n.ggrRows(rows)),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
              child: HorizontalScrollArea(child: child),
            ),
          ),
        ],
      ),
    ),
  );
}
