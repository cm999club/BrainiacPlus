/// Il fuoco della tastiera nelle impostazioni: in che ordine il Tab passa i
/// controlli, che li trovi tutti, e che quello che prende il fuoco si veda.
///
/// L'ordine di default di Flutter è quello di lettura, misurato sullo
/// schermo, e metteva insieme la testata fissa (barra del titolo, striscia
/// delle schede) e il contenuto che scorre: nel Motore largo, dopo l'ultima
/// riga della colonna di sinistra il Tab saliva alla striscia e poi tornava
/// nella colonna di destra; i controlli scorsi sopra la parte visibile,
/// con le coordinate negative, venivano prima della barra del titolo.
/// [SettingsTraversalGroup] tiene il contenuto in un blocco solo, dopo la
/// testata, nell'ordine in cui lo scrive il codice: dall'alto in basso, la
/// colonna di sinistra prima di quella di destra.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

/// Dà il fuoco a [node] e lo porta in vista, da sotto o da sopra.
///
/// Il richiamo di default della traversata
/// ([FocusTraversalPolicy.defaultTraversalRequestFocusCallback]) scorre solo
/// verso il basso col Tab e solo verso l'alto con Maiusc+Tab: un controllo
/// sopra la parte visibile (il primo della scheda dopo il giro dalla barra
/// del titolo, la colonna di destra dopo l'ultima riga di quella di
/// sinistra) prendeva il fuoco fuori dallo schermo, e nessuno lo vedeva.
/// Qui le due regole, una dopo l'altra: chi sta sotto sale fino al bordo di
/// sotto, chi sta sopra scende fino al bordo di sopra, chi si vede già
/// resta dov'è. Sempre di colpo: due scorrimenti animati insieme si
/// pesterebbero i piedi.
///
/// È un `TraversalRequestFocusCallback`, quello di
/// [settingsTraversalPolicy]. Lo usa la politica del gruppo da cui il fuoco
/// esce: un gruppo dentro le impostazioni con la politica di default (le
/// colonne del Motore largo, i gruppi dei pulsanti radio) scorre ancora
/// solo in una direzione.
void revealFocus(
  FocusNode node, {
  ScrollPositionAlignmentPolicy? alignmentPolicy,
  double? alignment,
  Duration? duration,
  Curve? curve,
}) {
  node.requestFocus();
  final context = node.context;
  if (context == null || !context.mounted) return;
  for (final policy in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ]) {
    unawaited(Scrollable.ensureVisible(context, alignmentPolicy: policy));
  }
}

/// La politica di traversata delle impostazioni: l'ordine del codice e
/// [revealFocus] a ogni passo. Per un gruppo nuovo dentro le impostazioni
/// (le colonne del Motore largo) basta passarla a `FocusTraversalGroup`.
FocusTraversalPolicy settingsTraversalPolicy() => _SettingsOrderPolicy();

/// L'ordine del codice: quello dell'albero dei widget, riletto a ogni Tab.
///
/// [WidgetOrderTraversalPolicy] da sola segue l'albero del fuoco, cioè
/// l'ordine in cui i nodi si sono attaccati, non quello in cui stanno: un
/// controllo che rinasce (una riga che la lista rifà tornando in vista, un
/// pulsante che compare dopo una risposta) finisce in coda, e il Tab ci
/// arrivava dopo l'ultimo controllo della scheda. Qui i membri del gruppo
/// si mettono nell'ordine in cui la visita dell'albero li incontra.
class _SettingsOrderPolicy extends WidgetOrderTraversalPolicy {
  _SettingsOrderPolicy() : super(requestFocusCallback: revealFocus);

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final nodes = descendants.toList();
    if (nodes.length < 2) return nodes;
    final root = _groupElementOf(nodes.first);
    if (root == null) return nodes;
    final wanted = <Element, FocusNode>{
      for (final node in nodes)
        if (node.context case final Element element) element: node,
    };
    // Un nodo senza elemento: meglio l'ordine di prima che uno a metà.
    if (wanted.length != nodes.length) return nodes;
    final sorted = <FocusNode>[];
    void visit(Element element) {
      final node = wanted[element];
      if (node != null) sorted.add(node);
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    // Un membro fuori dalla visita (un figlio che vive in un overlay): lo
    // stesso, l'ordine di prima.
    return sorted.length == nodes.length ? sorted : nodes;
  }

  /// L'elemento del `Focus` che il `FocusTraversalGroup` con questa
  /// politica mette attorno ai suoi figli: il primo antenato di [member],
  /// nell'albero del fuoco, il cui elemento sta sotto quel gruppo.
  Element? _groupElementOf(FocusNode member) {
    for (final ancestor in member.ancestors) {
      final context = ancestor.context;
      if (context is! Element || !context.mounted) continue;
      Widget? parent;
      context.visitAncestorElements((element) {
        parent = element.widget;
        return false;
      });
      final group = parent;
      if (group is FocusTraversalGroup && identical(group.policy, this)) {
        return context;
      }
    }
    return null;
  }
}

/// Un blocco della traversata delle impostazioni ([settingsTraversalPolicy]):
/// il Tab ne passa i controlli nell'ordine del codice, dopo quello che sta
/// prima del blocco e prima di quello che sta dopo, e ognuno si porta in
/// vista quando prende il fuoco.
///
/// Attorno al contenuto delle schede e alla schermata intera
/// (`ModernSettingsScreen`), alla lista delle pagine dedicate e alla pagina
/// intera (`SettingsSubpage`): dentro, il contenuto è un blocco solo; fuori,
/// anche il passo dalla testata al contenuto lo porta in vista.
class SettingsTraversalGroup extends StatefulWidget {
  final Widget child;

  const SettingsTraversalGroup({super.key, required this.child});

  @override
  State<SettingsTraversalGroup> createState() => _SettingsTraversalGroupState();
}

class _SettingsTraversalGroupState extends State<SettingsTraversalGroup> {
  /// Una per gruppo, per tutta la sua vita: la politica ricorda la storia
  /// delle frecce, e una nuova a ogni build la perderebbe.
  late final FocusTraversalPolicy _policy = settingsTraversalPolicy();

  @override
  Widget build(BuildContext context) =>
      FocusTraversalGroup(policy: _policy, child: widget.child);
}

/// Quanto una scheda corta, o una pagina dedicata, costruisce oltre la
/// parte visibile: tutto.
///
/// Il Tab trova solo i controlli costruiti. Una lista ne costruisce 250 px
/// oltre il bordo e butta quelli scorsi via più in alto: arrivati in fondo
/// col Tab e tornati alla barra del titolo, al giro dopo il Tab ripartiva
/// dal primo controllo rimasto, e i primi della Voce (la sorgente, la
/// prova del microfono, la lingua) o dei parametri del modello (i profili)
/// non si raggiungevano più. Sono poche schermate: si costruiscono intere,
/// e intere le vede anche Orca.
const ScrollCacheExtent settingsWholeTabCache = ScrollCacheExtent.pixels(
  100000,
);
