import 'package:material_ui/material_ui.dart';

/// Un'area che scorre in orizzontale **e lo dice**.
///
/// Serve perché due cose insieme rendevano invisibile metà di un blocco di
/// codice lungo o di una tabella larga, verificate entrambe nell'SDK
/// locale:
///
/// - `MaterialScrollBehavior.buildScrollbar` restituisce il figlio
///   **intatto** per `Axis.horizontal` (`material/app.dart:860-862`): una
///   barra di scorrimento orizzontale non arriva mai da sola, per quanto
///   si aspetti;
/// - la rotellina del mouse consegna solo `dy`, e uno scorrevole
///   orizzontale legge `dx` se non si tiene premuto Shift
///   (`widgets/scrollable.dart:932-951`): la rotella muove il blocco di
///   **zero pixel** e l'evento scivola al filo della conversazione.
///
/// Insieme: c'era dell'altro a destra, non si vedeva, e provando a
/// raggiungerlo scorreva la pagina. Con la barra sempre visibile almeno il
/// «c'è dell'altro» si vede, e il pollice si trascina.
class HorizontalScrollArea extends StatefulWidget {
  final Widget child;
  final EdgeInsets padding;

  const HorizontalScrollArea({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<HorizontalScrollArea> createState() => _HorizontalScrollAreaState();
}

class _HorizontalScrollAreaState extends State<HorizontalScrollArea> {
  // Un controller proprio: Scrollbar ne pretende uno condiviso con lo
  // scorrevole, o lancia quando ce n'è più d'uno nello stesso sottoalbero
  // — e qui ce n'è uno per blocco di codice.
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      scrollbarOrientation: ScrollbarOrientation.bottom,
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: widget.child,
      ),
    );
  }
}
