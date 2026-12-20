/// Le operazioni sul testo dell'editor di codice, senza widget: righe,
/// posizione del cursore, ricerca, rientri. Pure, così si provano da sole.
library;

import 'package:flutter/services.dart';

/// Il rientro che l'editor scrive con Tab: due spazi, come il resto del
/// codice dell'app (Dart, YAML, JSON formattato).
const kCodeIndent = '  ';

/// Dove comincia ogni riga di [text]: sempre almeno una (lo 0).
List<int> lineStarts(String text) {
  final starts = <int>[0];
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0A) starts.add(i + 1);
  }
  return starts;
}

/// Riga e colonna (da 1) di [offset] in [text], come le dice un IDE.
({int line, int column}) caretPosition(String text, int offset) {
  final at = offset.clamp(0, text.length);
  var line = 1;
  var lineStart = 0;
  for (var i = 0; i < at; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      line++;
      lineStart = i + 1;
    }
  }
  return (line: line, column: at - lineStart + 1);
}

/// Quanto è lunga la riga più lunga, in colonne: un Tab vale 8, così la
/// larghezza stimata non è mai più corta di quella disegnata.
int longestLineColumns(String text) {
  var longest = 0;
  var current = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x0A) {
      if (current > longest) longest = current;
      current = 0;
    } else {
      // Tab e caratteri larghi (CJK, emoji) contano di più: meglio una
      // riga un po' più larga che una che va a capo e sfasa i numeri.
      current += c == 0x09 ? 8 : (c > 0x2E7F ? 2 : 1);
    }
  }
  return current > longest ? current : longest;
}

/// Le occorrenze di [query] in [text], in ordine, senza sovrapposizioni.
List<TextRange> findMatches(
  String text,
  String query, {
  bool caseSensitive = false,
  int limit = 5000,
}) {
  if (query.isEmpty) return const [];
  final hay = caseSensitive ? text : text.toLowerCase();
  final needle = caseSensitive ? query : query.toLowerCase();
  final out = <TextRange>[];
  var from = 0;
  while (out.length < limit) {
    final at = hay.indexOf(needle, from);
    if (at < 0) break;
    out.add(TextRange(start: at, end: at + needle.length));
    from = at + needle.length;
  }
  return out;
}

/// «:42» nel campo di ricerca: la riga dove andare, o null.
int? goToLineQuery(String query) {
  final m = RegExp(r'^:(\d{1,7})$').firstMatch(query.trim());
  return m == null ? null : int.parse(m.group(1)!);
}

/// Il primo carattere della riga [line] (da 1), dentro il testo.
int offsetOfLine(String text, int line) {
  final starts = lineStarts(text);
  final i = (line - 1).clamp(0, starts.length - 1);
  return starts[i];
}

/// Invio: a capo con lo stesso rientro della riga, e un livello in più
/// dopo una parentesi aperta o i due punti (Python, YAML).
TextEditingValue newlineWithIndent(TextEditingValue value) {
  final sel = value.selection;
  if (!sel.isValid) return value;
  final text = value.text;
  final lineStart = sel.start == 0
      ? 0
      : text.lastIndexOf('\n', sel.start - 1) + 1;
  final before = text.substring(lineStart, sel.start);
  final lead = RegExp(r'^[ \t]*').firstMatch(before)!.group(0)!;
  final trimmed = before.trimRight();
  final opens =
      trimmed.endsWith('{') ||
      trimmed.endsWith('(') ||
      trimmed.endsWith('[') ||
      trimmed.endsWith(':');
  var insert = '\n$lead${opens ? kCodeIndent : ''}';
  var caretShift = insert.length;
  // `{|}` diventa tre righe con il cursore in mezzo, come negli IDE.
  final after = text.substring(sel.end);
  final closes =
      opens &&
      after.isNotEmpty &&
      const {'}', ')', ']'}.contains(after[0]) &&
      !trimmed.endsWith(':');
  if (closes) insert = '$insert\n$lead';
  final next = text.replaceRange(sel.start, sel.end, insert);
  return TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: sel.start + caretShift),
  );
}

/// Tab e Maiusc+Tab: senza selezione su più righe Tab scrive il rientro;
/// con una selezione che tocca più righe sposta tutte quelle righe.
/// Maiusc+Tab toglie fino a un livello da ogni riga toccata.
TextEditingValue indentLines(TextEditingValue value, {bool outdent = false}) {
  final sel = value.selection;
  if (!sel.isValid) return value;
  final text = value.text;
  final multiLine = text.substring(sel.start, sel.end).contains('\n');
  if (!outdent && !multiLine) {
    final next = text.replaceRange(sel.start, sel.end, kCodeIndent);
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: sel.start + kCodeIndent.length,
      ),
    );
  }
  final first = sel.start == 0 ? 0 : text.lastIndexOf('\n', sel.start - 1) + 1;
  // Una selezione che finisce all'inizio di una riga non la tocca.
  final endAt = (sel.end > sel.start && text[sel.end - 1] == '\n')
      ? sel.end - 1
      : sel.end;
  final lastNl = text.indexOf('\n', endAt);
  final last = lastNl < 0 ? text.length : lastNl;
  final block = text.substring(first, last).split('\n');
  var startShift = 0;
  var total = 0;
  final changed = <String>[];
  for (var i = 0; i < block.length; i++) {
    final line = block[i];
    if (outdent) {
      var cut = 0;
      while (cut < kCodeIndent.length &&
          cut < line.length &&
          (line[cut] == ' ' || line[cut] == '\t')) {
        if (line[cut] == '\t') {
          cut++;
          break;
        }
        cut++;
      }
      changed.add(line.substring(cut));
      if (i == 0) startShift = -cut;
      total -= cut;
    } else {
      changed.add('$kCodeIndent$line');
      if (i == 0) startShift = kCodeIndent.length;
      total += kCodeIndent.length;
    }
  }
  final next = text.replaceRange(first, last, changed.join('\n'));
  if (sel.isCollapsed) {
    final at = (sel.start + startShift).clamp(first, next.length);
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: at),
    );
  }
  return TextEditingValue(
    text: next,
    selection: TextSelection(
      baseOffset: (sel.start + startShift).clamp(first, next.length),
      extentOffset: (sel.end + total).clamp(0, next.length),
    ),
  );
}
