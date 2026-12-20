import 'dart:convert';

/// Il numero (nonce) di uno script dello strumento `browser`, dalla sua
/// richiesta: Playwright lo mette in testa a `code`, Chrome DevTools in testa
/// a `function`. Null se lo script non ne ha uno.
String? scriptNonceIn(Map<String, dynamic> args) {
  final source = args['code'] ?? args['function'];
  if (source is! String) return null;
  return _nonceHead.firstMatch(source)?.group(1);
}

final _nonceHead = RegExp(
  r'^async \((?:page|\.\.\.a)\) => \["([0-9a-f]{32})", ',
);

/// La risposta [reply] di un motore finto come la darebbe il motore vero a
/// uno script col numero di [args]: il valore diventa `[numero, valore]`.
/// I test scrivono le risposte col solo valore; Playwright lo ha nella riga
/// dopo un `### Result` in cima, Chrome DevTools nel primo blocco ```json.
/// Una richiesta senza numero lascia la risposta com'è.
String withScriptNonce(String reply, Map<String, dynamic> args) {
  final nonce = scriptNonceIn(args);
  if (nonce == null) return reply;
  final head = jsonEncode(nonce);
  final lines = reply.split('\n');
  final first = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (first >= 0 &&
      lines[first].trimRight() == '### Result' &&
      first + 1 < lines.length) {
    lines[first + 1] = '[$head,${lines[first + 1].trim()}]';
    return lines.join('\n');
  }
  final open = lines.indexWhere((l) => l.trim() == '```json');
  if (open < 0) return reply;
  var close = lines.indexWhere((l) => l.trim() == '```', open + 1);
  if (close < 0) close = lines.length;
  return [
    ...lines.sublist(0, open + 1),
    '[$head,${lines.sublist(open + 1, close).join('\n')}]',
    ...lines.sublist(close),
  ].join('\n');
}
