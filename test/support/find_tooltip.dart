// `find.byTooltip` di flutter_test conosce solo il Tooltip di
// `package:flutter/material.dart`. L'app usa quello di `material_ui`, che è
// un'altra classe: per un suggerimento escluso dalla semantica (o vuoto) il
// cercatore di flutter_test non trova niente, e un `findsNothing` passerebbe
// a vuoto. Questo è lo stesso cercatore, col Tooltip dell'app.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Tooltip;

/// I widget col suggerimento [message]: come `find.byTooltip`, ma per il
/// `Tooltip` di `material_ui`.
Finder findTooltip(Pattern message, {bool skipOffstage = true}) {
  bool says(String text) =>
      message is RegExp ? message.hasMatch(text) : text == message;
  return find.byWidgetPredicate((Widget widget) {
    // Senza semantica (o senza testo) il RawTooltip non porta la frase: si
    // legge dal Tooltip.
    if (widget is Tooltip) {
      final text = widget.message ?? widget.richMessage!.toPlainText();
      if ((widget.excludeFromSemantics ?? false) || text.isEmpty) {
        return says(text);
      }
    }
    return widget is RawTooltip && says(widget.semanticsTooltip ?? '');
  }, skipOffstage: skipOffstage);
}
