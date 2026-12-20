/// Le categorie delle app della suite, per filtrare e raggruppare il pannello
/// «App creative» di un progetto.
///
/// Dati puri, come il catalogo: niente widget e niente colori (l'accento di
/// ogni categoria sta nel pannello, sulla tavolozza dell'HUD). Un'app che la
/// tabella non conosce (quelle solo del Launcher, della comunità) cade in
/// [CraftCategory.other].
library;

import 'craft_suite.dart';

enum CraftCategory {
  images('Immagini'),
  videoAudio('Video e audio'),
  design('Design'),
  documents('Documenti'),
  threeD('3D e CAD'),
  other('Altro');

  const CraftCategory(this.label);

  /// L'etichetta in italiano, come appare nei filtri e nelle intestazioni.
  final String label;
}

/// Le 12 app della suite per categoria. Un test verifica che le chiavi siano
/// esattamente gli id di [craftSuite].
const Map<String, CraftCategory> kCraftCategoryByApp = {
  'photocraft': CraftCategory.images,
  'vectorcraft': CraftCategory.images,
  'lightcraft': CraftCategory.images,
  'effectcraft': CraftCategory.images,
  'gridcraft': CraftCategory.images,
  'filmcraft': CraftCategory.videoAudio,
  'soundcraft': CraftCategory.videoAudio,
  'designcraft': CraftCategory.design,
  'pdfcraft': CraftCategory.documents,
  'wordcraft': CraftCategory.documents,
  'deckcraft': CraftCategory.documents,
  'cadcraft': CraftCategory.threeD,
};

/// La categoria di [app]: quella della tabella, altrimenti [CraftCategory.other].
CraftCategory craftCategoryOf(CraftApp app) =>
    kCraftCategoryByApp[app.id] ?? CraftCategory.other;
