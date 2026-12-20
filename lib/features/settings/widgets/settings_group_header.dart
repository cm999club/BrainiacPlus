import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/heading_semantics.dart';
import 'settings_section_label.dart';

/// L'intestazione di un gruppo di sezioni: l'occhiello delle impostazioni
/// ([SettingsSectionLabel]) e, sotto, una riga che dice a quale domanda
/// risponde il gruppo («Quale programma risponde, e dove.»).
///
/// Un occhiello da solo nomina il gruppo; chi cerca «dove si cambia X» deve
/// però sapere cosa c'è dentro senza aprire ogni sezione. L'occhiello resta
/// l'intestazione per chi naviga a titoli, come in [SettingsSectionLabel];
/// la riga sotto è testo, letto subito dopo.
class SettingsGroupHeader extends StatelessWidget {
  /// Il nome del gruppo, in maiuscolo come gli occhielli («MOTORE»).
  final String label;

  /// Una riga, una frase: a cosa risponde il gruppo.
  final String description;

  const SettingsGroupHeader(this.label, {super.key, required this.description});

  /// Il colore della riga sotto l'occhiello.
  ///
  /// Sulla notte del tema scuro il bianco al 60% delle righe d'aiuto, un
  /// passo dietro l'occhiello corallo. Sul gradiente indaco-viola che la
  /// schermata dipinge nel tema chiaro solo il bianco pieno arriva a 4,5:1
  /// (vedi [SettingsSectionLabel.colorOf]): lì è bianco come l'occhiello, e
  /// la distanza la fanno la taglia e il carattere.
  static Color descriptionColorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: 0.6)
      : Colors.white;

  @override
  Widget build(BuildContext context) {
    // Lo stesso rientro dell'occhiello: le due righe stanno sulla griglia a
    // 24 (+4) della striscia delle schede, come ogni altro occhiello.
    //
    // Due nodi, ognuno il suo: dentro la lista di una scheda ogni figlio è
    // un nodo solo, e i due testi finivano lì insieme, sotto la bandiera
    // dell'intestazione. Chi salta da un titolo all'altro sentiva
    // «AUTONOMIA, Quanto fa da solo…» a ogni gruppo; nel Motore largo le
    // due frasi di MODELLI e IMMAGINI si staccavano dai loro titoli e
    // finivano insieme nel nodo delle due colonne. L'intestazione è di
    // livello 2: sotto il titolo della pagina, sopra le testate delle card.
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HeadingSemantics(
            level: 2,
            child: Text(label, style: SettingsSectionLabel.styleOf(context)),
          ),
          const SizedBox(height: 4),
          Semantics(
            container: true,
            child: Text(
              description,
              style: TextStyle(
                color: descriptionColorOf(context),
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
