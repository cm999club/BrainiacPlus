import 'package:material_ui/material_ui.dart';

/// [button] col suggerimento [message] (se c'è), anche per Orca.
///
/// Un `Tooltip` intorno a un `TextButton` o a un `FilledButton` non mette
/// il suggerimento sul nodo del pulsante: il pulsante è un nodo a sé, e il
/// suggerimento sale al contenitore di sopra (la stanza intera lo
/// prenderebbe come sua descrizione). `MergeSemantics` fa del pulsante e
/// del suo suggerimento un nodo solo: chi legge lo schermo sente il perché
/// di un pulsante spento proprio su quel pulsante. `IconButton.tooltip` e
/// `PopupMenuButton.tooltip` lo fanno già da sé.
Widget buttonTip(String? message, Widget button) => message == null
    ? button
    : MergeSemantics(
        child: Tooltip(message: message, child: button),
      );
