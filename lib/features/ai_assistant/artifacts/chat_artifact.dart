/// Gli «Artefatti» della chat: un contenuto a sé (un documento, una pagina
/// HTML, un file di codice, un'immagine SVG) che il modello scrive dentro
/// la risposta quando la persona lo chiede, e che la chat mostra come una
/// card da aprire nel pannello laterale invece che come una colata di testo.
///
/// Il modello lo scrive così, in mezzo alla risposta:
///
///     <artifact title="Piano di lancio" type="markdown">
///     # Piano di lancio
///     …
///     </artifact>
///
/// Un tag XML e non un blocco ``` perché il contenuto di un documento ha
/// spesso blocchi di codice suoi, e i modelli locali sbagliano i recinti
/// più lunghi; i tag li scrivono bene (come `<think>`).
///
/// Dart puro: si prova senza widget. Niente si perde — il testo fuori dai
/// tag resta com'è, e un tag non chiuso (risposta ancora in arrivo) è un
/// artefatto che si sta scrivendo.
library;

enum ArtifactType {
  markdown('md'),
  html('html'),
  code('txt'),
  svg('svg');

  /// Estensione del file quando si salva (per [code] la decide il
  /// linguaggio, vedi [ChatArtifact.extension]).
  final String ext;

  const ArtifactType(this.ext);

  static ArtifactType parse(String? raw, {String? language}) {
    final t = (raw ?? '').trim().toLowerCase();
    return switch (t) {
      'html' || 'text/html' || 'page' || 'web' => ArtifactType.html,
      'svg' || 'image/svg+xml' || 'image' => ArtifactType.svg,
      'code' || 'application/code' || 'script' => ArtifactType.code,
      'markdown' ||
      'md' ||
      'text/markdown' ||
      'document' ||
      'doc' ||
      'text' => ArtifactType.markdown,
      // Senza tipo: un linguaggio dice codice, altrimenti è un documento.
      _ when language != null && language.isNotEmpty => ArtifactType.code,
      _ => ArtifactType.markdown,
    };
  }
}

class ChatArtifact {
  final String title;
  final ArtifactType type;

  /// Linguaggio di un artefatto di codice (`dart`, `python`, …).
  final String? language;
  final String content;

  /// False finché il tag non è chiuso: la risposta sta ancora arrivando.
  final bool complete;

  const ChatArtifact({
    required this.title,
    required this.type,
    required this.content,
    this.language,
    this.complete = true,
  });

  /// Lo stesso artefatto riscritto più avanti (una seconda versione) ha lo
  /// stesso titolo e tipo: il pannello aperto segue la versione nuova.
  String get id => '${type.name}:${title.trim().toLowerCase()}';

  int get lineCount =>
      content.isEmpty ? 0 : '\n'.allMatches(content).length + 1;

  String get extension {
    if (type != ArtifactType.code) return type.ext;
    return _codeExtensions[(language ?? '').toLowerCase()] ??
        ((language ?? '').isEmpty ? 'txt' : language!.toLowerCase());
  }

  /// Un nome di file sicuro: lettere, cifre e trattini, mai una barra.
  String get fileName {
    final slug = title
        .toLowerCase()
        .replaceAll(RegExp(r'[àáâä]'), 'a')
        .replaceAll(RegExp(r'[èéêë]'), 'e')
        .replaceAll(RegExp(r'[ìíîï]'), 'i')
        .replaceAll(RegExp(r'[òóôö]'), 'o')
        .replaceAll(RegExp(r'[ùúûü]'), 'u')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final base = slug.isEmpty ? 'artefatto' : slug;
    return '${base.length > 60 ? base.substring(0, 60) : base}.$extension';
  }
}

const _codeExtensions = {
  'dart': 'dart',
  'python': 'py',
  'py': 'py',
  'javascript': 'js',
  'js': 'js',
  'typescript': 'ts',
  'ts': 'ts',
  'bash': 'sh',
  'sh': 'sh',
  'shell': 'sh',
  'yaml': 'yaml',
  'yml': 'yaml',
  'json': 'json',
  'kotlin': 'kt',
  'rust': 'rs',
  'go': 'go',
  'java': 'java',
  'css': 'css',
  'sql': 'sql',
  'c': 'c',
  'cpp': 'cpp',
  'c++': 'cpp',
  'swift': 'swift',
};

/// Un pezzo della risposta: testo da leggere come Markdown, oppure un
/// artefatto.
sealed class ReplySegment {
  const ReplySegment();
}

class TextSegment extends ReplySegment {
  final String text;
  const TextSegment(this.text);
}

class ArtifactSegment extends ReplySegment {
  final ChatArtifact artifact;
  const ArtifactSegment(this.artifact);
}

final _open = RegExp(r'<artifact\b([^>]*)>', caseSensitive: false);
final _close = RegExp(r'</artifact\s*>', caseSensitive: false);
final _attr = RegExp(
  r'''([A-Za-z_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''',
);

/// Gli attributi di `<artifact …>`: `title`, `type`, `language`.
Map<String, String> _attributes(String raw) => {
  for (final m in _attr.allMatches(raw))
    m.group(1)!.toLowerCase(): m.group(2) ?? m.group(3) ?? m.group(4) ?? '',
};

/// Dentro un blocco ``` un tag è codice d'esempio, non un artefatto: le
/// posizioni dei recinti dicono dove non cercare.
List<(int, int)> _fencedRanges(String text) {
  final ranges = <(int, int)>[];
  final fence = RegExp(r'^[ \t]*(`{3,})[^\n]*$', multiLine: true);
  final matches = fence.allMatches(text).toList();
  var i = 0;
  while (i < matches.length) {
    final start = matches[i];
    final ticks = start.group(1)!.length;
    var j = i + 1;
    while (j < matches.length &&
        (matches[j].group(1)!.length < ticks ||
            matches[j].group(0)!.trim().length !=
                matches[j].group(1)!.length)) {
      j++;
    }
    final end = j < matches.length ? matches[j].end : text.length;
    ranges.add((start.start, end));
    i = j + 1;
  }
  return ranges;
}

/// La risposta divisa in testo e artefatti, nell'ordine in cui il modello
/// li ha scritti. Senza artefatti: un solo [TextSegment] con tutto.
List<ReplySegment> splitArtifacts(String reply) {
  if (!reply.toLowerCase().contains('<artifact')) return [TextSegment(reply)];
  final fenced = _fencedRanges(reply);
  bool inFence(int at) => fenced.any((r) => at >= r.$1 && at < r.$2);

  final segments = <ReplySegment>[];
  var cursor = 0;
  var search = 0;
  while (true) {
    final open = _open.allMatches(reply, search).firstOrNull;
    if (open == null) break;
    if (inFence(open.start)) {
      search = open.end;
      continue;
    }
    final before = reply.substring(cursor, open.start);
    if (before.trim().isNotEmpty) segments.add(TextSegment(before));
    final attrs = _attributes(open.group(1)!);
    final close = _close.firstMatch(reply.substring(open.end));
    final body = close == null
        ? reply.substring(open.end)
        : reply.substring(open.end, open.end + close.start);
    final language = attrs['language'] ?? attrs['lang'];
    segments.add(
      ArtifactSegment(
        ChatArtifact(
          title: (attrs['title'] ?? '').trim().isEmpty
              ? 'Senza titolo'
              : attrs['title']!.trim(),
          type: ArtifactType.parse(attrs['type'], language: language),
          language: (language == null || language.isEmpty) ? null : language,
          content: _trimBody(body),
          complete: close != null,
        ),
      ),
    );
    if (close == null) {
      cursor = reply.length;
      break;
    }
    cursor = open.end + close.end;
    search = cursor;
  }
  if (cursor < reply.length) {
    final rest = reply.substring(cursor);
    if (rest.trim().isNotEmpty) segments.add(TextSegment(rest));
  }
  return segments.isEmpty ? [TextSegment(reply)] : segments;
}

/// Il contenuto senza la riga vuota dopo il tag e prima della chiusura; se
/// il modello l'ha avvolto per abitudine in un ``` solo, il recinto si
/// toglie (resta il contenuto).
String _trimBody(String body) {
  var b = body.replaceAll('\r\n', '\n');
  b = b.replaceFirst(RegExp(r'^[ \t]*\n'), '');
  b = b.replaceFirst(RegExp(r'\n[ \t]*$'), '');
  final wrapped = RegExp(r'^```[\w+-]*\n([\s\S]*?)\n```$').firstMatch(b.trim());
  if (wrapped != null) return wrapped.group(1)!;
  return b;
}

/// Tutti gli artefatti di una risposta, nell'ordine in cui sono scritti.
List<ChatArtifact> artifactsIn(String reply) => [
  for (final s in splitArtifacts(reply))
    if (s is ArtifactSegment) s.artifact,
];
