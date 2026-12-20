/// A small Markdown reader for chat replies: the subset models actually
/// write — headings, bullet and numbered lists, fenced code, quotes and
/// paragraphs, with **bold**, *italic*, `code` and [links](url) inline.
///
/// Hand-rolled because the pubspec is locked (no markdown package), and
/// kept pure so the parsing is tested without widgets. Anything it does not
/// understand stays as plain text: never lose a character of the reply.
///
/// Le tabelle sono arrivate dopo, per un motivo preciso: a «elencali con
/// il linguaggio di ciascuno» il modello risponde con una tabella, e
/// senza questo genere di blocco finiva tutta in un paragrafo solo, una
/// colata di pipe.
library;

enum MdBlockKind {
  paragraph,
  heading,
  bullet,
  numbered,
  code,
  quote,
  rule,
  table,
}

class MdBlock {
  final MdBlockKind kind;

  /// Text of the block (for lists: one item; for code: the raw code).
  final String text;

  /// Heading level (1–3), list number, or 0.
  final int level;

  /// Fenced code language, if given.
  final String? language;

  /// Righe della tabella, intestazione compresa come prima riga. Vuoto
  /// per ogni altro genere di blocco.
  final List<List<String>> rows;

  /// Quanto è annidata una voce d'elenco: 0 in cima, 1 sotto una voce, …
  final int depth;

  /// Una casella `- [ ]` / `- [x]`: null per le voci normali.
  final bool? checked;

  /// Un riquadro `> [!NOTE]` (NOTE, TIP, IMPORTANT, WARNING, CAUTION),
  /// in minuscolo; null per una citazione semplice.
  final String? callout;

  const MdBlock(
    this.kind,
    this.text, {
    this.level = 0,
    this.language,
    this.rows = const [],
    this.depth = 0,
    this.checked,
    this.callout,
  });

  MdBlock _withText(String text) => MdBlock(
    kind,
    text,
    level: level,
    language: language,
    rows: rows,
    depth: depth,
    checked: checked,
    callout: callout,
  );

  @override
  String toString() => '$kind($level, ${language ?? ''}): $text';
}

final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
final _bullet = RegExp(r'^([ \t]*)[-*+]\s+(.*)$');
final _numbered = RegExp(r'^([ \t]*)(\d+)[.)]\s+(.*)$');
final _task = RegExp(r'^\[([ xX])\]\s+(.*)$');
final _callout = RegExp(
  r'^\[!(note|tip|important|warning|caution)\]\s*(.*)$',
  caseSensitive: false,
);

/// Due spazi (o un tab) per livello, come scrivono i modelli; al più 4.
int _depthOf(String indent) {
  final spaces = indent.replaceAll('\t', '    ').length;
  return (spaces ~/ 2).clamp(0, 4);
}

bool _isListy(MdBlock b) =>
    b.kind == MdBlockKind.bullet || b.kind == MdBlockKind.numbered;
// Three or more backticks: a longer fence lets a block contain ``` itself
// (a README read by the agent), and only a fence at least as long closes it.
final _fence = RegExp(r'^\s*(`{3,})\s*([\w+-]*)\s*$');
final _rule = RegExp(r'^\s*(-{3,}|\*{3,}|_{3,})\s*$');
// La riga di separazione di una tabella: |---|:--:|---:|
final _tableRule = RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$');
bool _looksLikeRow(String line) => line.trim().contains('|');

/// Divide una riga di tabella in celle, togliendo le pipe ai bordi.
List<String> _cells(String line) {
  var t = line.trim();
  if (t.startsWith('|')) t = t.substring(1);
  if (t.endsWith('|')) t = t.substring(0, t.length - 1);
  return t.split('|').map((c) => c.trim()).toList();
}

List<MdBlock> parseMarkdownBlocks(String source) {
  final lines = source.replaceAll('\r\n', '\n').split('\n');
  final blocks = <MdBlock>[];
  final paragraph = <String>[];

  void flush() {
    if (paragraph.isEmpty) return;
    blocks.add(MdBlock(MdBlockKind.paragraph, paragraph.join('\n')));
    paragraph.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final fence = _fence.firstMatch(line);
    if (fence != null) {
      flush();
      final ticks = fence.group(1)!.length;
      final lang = fence.group(2)!;
      final closing = RegExp('^\\s*`{$ticks,}\\s*\$');
      final code = <String>[];
      i++;
      // An unclosed fence (a reply still streaming) runs to the end: the
      // code shows as code while it arrives.
      while (i < lines.length && !closing.hasMatch(lines[i])) {
        code.add(lines[i]);
        i++;
      }
      i++; // closing fence
      blocks.add(
        MdBlock(
          MdBlockKind.code,
          code.join('\n'),
          language: lang.isEmpty ? null : lang,
        ),
      );
      continue;
    }
    if (line.trim().isEmpty) {
      flush();
      i++;
      continue;
    }
    // Una riga rientrata subito sotto una voce d'elenco ne è il seguito,
    // non un paragrafo nuovo: «- **Nome**\n  la spiegazione».
    if (paragraph.isEmpty &&
        blocks.isNotEmpty &&
        _isListy(blocks.last) &&
        line.startsWith(RegExp(r'[ \t]{2,}')) &&
        !_bullet.hasMatch(line) &&
        !_numbered.hasMatch(line) &&
        i > 0 &&
        lines[i - 1].trim().isNotEmpty) {
      final last = blocks.removeLast();
      blocks.add(last._withText('${last.text}\n${line.trim()}'));
      i++;
      continue;
    }
    // Tabella: una riga con pipe seguita dalla riga di separazione. Va
    // provata PRIMA di _rule, perché `|---|---|` contiene trattini e
    // altrimenti passerebbe per una linea orizzontale.
    if (_looksLikeRow(line) &&
        i + 1 < lines.length &&
        _tableRule.hasMatch(lines[i + 1]) &&
        _looksLikeRow(lines[i + 1])) {
      flush();
      final rows = <List<String>>[_cells(line)];
      i += 2; // intestazione + separatore
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          _looksLikeRow(lines[i])) {
        rows.add(_cells(lines[i]));
        i++;
      }
      blocks.add(
        MdBlock(
          MdBlockKind.table,
          // Il testo grezzo resta: la promessa del file è non perdere un
          // carattere della risposta, e chi non sa disegnare tabelle può
          // sempre ripiegare su questo.
          rows.map((r) => r.join(' | ')).join('\n'),
          rows: rows,
        ),
      );
      continue;
    }
    if (_rule.hasMatch(line)) {
      flush();
      blocks.add(const MdBlock(MdBlockKind.rule, ''));
      i++;
      continue;
    }
    final h = _heading.firstMatch(line);
    if (h != null) {
      flush();
      final level = h.group(1)!.length.clamp(1, 3);
      blocks.add(
        MdBlock(MdBlockKind.heading, h.group(2)!.trim(), level: level),
      );
      i++;
      continue;
    }
    final b = _bullet.firstMatch(line);
    if (b != null) {
      flush();
      final task = _task.firstMatch(b.group(2)!);
      blocks.add(
        MdBlock(
          MdBlockKind.bullet,
          task?.group(2) ?? b.group(2)!,
          depth: _depthOf(b.group(1)!),
          checked: task == null ? null : task.group(1) != ' ',
        ),
      );
      i++;
      continue;
    }
    final n = _numbered.firstMatch(line);
    if (n != null) {
      flush();
      blocks.add(
        MdBlock(
          MdBlockKind.numbered,
          n.group(3)!,
          level: int.tryParse(n.group(2)!) ?? 1,
          depth: _depthOf(n.group(1)!),
        ),
      );
      i++;
      continue;
    }
    if (line.trimLeft().startsWith('>')) {
      flush();
      // Le righe `>` di fila sono una citazione sola: prima ognuna era un
      // riquadro a sé, con una riga vuota fra l'una e l'altra.
      final quoted = <String>[];
      while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
        var q = lines[i].trimLeft().substring(1);
        if (q.startsWith(' ')) q = q.substring(1);
        quoted.add(q);
        i++;
      }
      String? callout;
      final c = quoted.isEmpty ? null : _callout.firstMatch(quoted.first);
      if (c != null) {
        callout = c.group(1)!.toLowerCase();
        final rest = c.group(2)!.trim();
        if (rest.isEmpty) {
          quoted.removeAt(0);
        } else {
          quoted[0] = rest;
        }
      }
      blocks.add(
        MdBlock(MdBlockKind.quote, quoted.join('\n'), callout: callout),
      );
      continue;
    }
    paragraph.add(line);
    i++;
  }
  flush();
  return blocks;
}

enum MdSpanStyle { plain, bold, italic, code, link, strike }

class MdSpan {
  final String text;
  final MdSpanStyle style;

  /// Target of a link span.
  final String? url;

  const MdSpan(this.text, [this.style = MdSpanStyle.plain, this.url]);

  @override
  String toString() => '$style:$text${url == null ? '' : '→$url'}';
}

final _inline = RegExp(
  r'(`[^`\n]+`)'
  r'|(\*\*[^*\n]+\*\*)'
  r'|(__[^_\n]+__)'
  r'|(\[[^\]\n]+\]\([^)\s]+\))'
  r'|(\*[^*\s][^*\n]*\*)'
  r'|(~~[^~\n]+~~)'
  // Un indirizzo nudo è un link: i modelli scrivono spesso
  // «fonte: https://…» senza le parentesi quadre.
  r'|(https?://[^\s<>()\[\]`]+)',
);

/// La punteggiatura che chiude una frase non fa parte dell'indirizzo.
final _urlTail = RegExp(r'[.,;:!?»"\x27]+$');

List<MdSpan> parseInline(String text) {
  final spans = <MdSpan>[];
  var last = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > last) spans.add(MdSpan(text.substring(last, m.start)));
    final token = m.group(0)!;
    if (m.group(1) != null) {
      spans.add(MdSpan(token.substring(1, token.length - 1), MdSpanStyle.code));
    } else if (m.group(2) != null || m.group(3) != null) {
      spans.add(MdSpan(token.substring(2, token.length - 2), MdSpanStyle.bold));
    } else if (m.group(4) != null) {
      final close = token.indexOf('](');
      spans.add(
        MdSpan(
          token.substring(1, close),
          MdSpanStyle.link,
          token.substring(close + 2, token.length - 1),
        ),
      );
    } else if (m.group(6) != null) {
      spans.add(
        MdSpan(token.substring(2, token.length - 2), MdSpanStyle.strike),
      );
    } else if (m.group(7) != null) {
      final tail = _urlTail.firstMatch(token);
      final url = tail == null ? token : token.substring(0, tail.start);
      spans.add(MdSpan(url, MdSpanStyle.link, url));
      if (tail != null) spans.add(MdSpan(tail.group(0)!));
    } else {
      spans.add(
        MdSpan(token.substring(1, token.length - 1), MdSpanStyle.italic),
      );
    }
    last = m.end;
  }
  if (last < text.length) spans.add(MdSpan(text.substring(last)));
  return spans;
}
